package main

import (
	"bytes"
	"context"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type memoryObjects struct {
	mu          sync.Mutex
	data        map[string][]byte
	unavailable bool
	report      func(string, int64, int64, time.Duration, bool)
}

func newMemoryObjects() *memoryObjects { return &memoryObjects{data: map[string][]byte{}} }
func (m *memoryObjects) Put(_ context.Context, key string, src io.ReadSeeker, size int64, digest string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	body, err := io.ReadAll(src)
	if m.report != nil {
		m.report("PUT", int64(len(body)), 0, time.Millisecond, m.unavailable)
	}
	if err != nil || m.unavailable || int64(len(body)) != size || checksum(string(body)) != digest {
		return errObjectUnavailable
	}
	if old, ok := m.data[key]; ok && !bytes.Equal(old, body) {
		return errConflict
	}
	m.data[key] = body
	return nil
}
func (m *memoryObjects) Get(_ context.Context, key string, dst io.Writer, size int64, digest string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	body, ok := m.data[key]
	if !ok {
		return os.ErrNotExist
	}
	n, err := dst.Write(body)
	if m.report != nil {
		m.report("GET", 0, int64(n), time.Millisecond, m.unavailable)
	}
	if err != nil || m.unavailable || int64(n) != size || checksum(string(body)) != digest {
		return errObjectUnavailable
	}
	return nil
}

func TestObjectCommitRepairAndTraffic(t *testing.T) {
	h := serve(t, t.TempDir())
	objects := newMemoryObjects()
	objects.report = h.traffic.remote
	h.objects = objects
	const data = "0123456789"
	digest := checksum(data)
	path := prefix + "/assets/" + digest
	key := workspaceKey(ws, digest)
	objects.unavailable = true
	expect(t, call(h, "PUT", path, data), 503)
	objects.unavailable = false
	objects.data[key] = []byte(data)
	expect(t, call(h, "GET", path, ""), 404) // remote orphan, no workspace record
	expect(t, call(h, "PUT", path, data), 204)
	expect(t, call(h, "HEAD", path, ""), 200)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)), 200)
	local := filepath.Join(h.root, ws, "assets", digest)
	if err := os.Remove(local); err != nil {
		t.Fatal(err)
	}
	objects.data[key] = []byte("corruption")
	expect(t, call(h, "GET", path, ""), 503)
	if _, err := os.Stat(local); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("published failed GET: %v", err)
	}
	objects.data[key] = []byte(data)
	r := httptest.NewRequest("GET", path, nil)
	r.Header.Set("Authorization", "Bearer "+testToken)
	r.Header.Set("Range", "bytes=2-4")
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if got := expect(t, w, 206); got != "234" {
		t.Fatal(got)
	}
	if raw, err := os.ReadFile(local); err != nil || string(raw) != data {
		t.Fatal("failed repair", err)
	}
	objects.unavailable = true
	expect(t, call(h, "GET", path, ""), 200) // committed copy remains usable
	const status = "/internal/status?attachments=1"
	expect(t, call(h, "GET", status, ""), 401)
	raw := expect(t, requestAs(h, probeToken, "GET", status, ""), 200)
	var report trafficReport
	if err := json.Unmarshal([]byte(raw), &report); err != nil {
		t.Fatal(err)
	}
	if !report.R2 || report.Since.IsZero() || strings.Contains(raw, digest) || strings.Contains(raw, ws) {
		t.Fatal(raw)
	}
	if got := report.Routes[workspaceFile]; got.Requests != 7 || got.Received != 20 || got.Failed != 3 || got.Sent < 13 {
		t.Fatal(raw)
	}
	if got := report.Routes[objectPut]; got.Requests != 2 || got.Sent != 20 || got.Failed != 1 {
		t.Fatal(raw)
	}
	if got := report.Routes[objectGet]; got.Requests != 2 || got.Received != 20 {
		t.Fatal(raw)
	}
}

func TestObjectTransferFailureRetainsSource(t *testing.T) {
	h := serve(t, t.TempDir())
	objects := newMemoryObjects()
	h.objects = objects
	const data = "source"
	path := "/assets/" + checksum(data)
	expect(t, call(h, "PUT", prefix+path, data), 204)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
	in := transferRequest{RequestID: uid(78), Destination: other, Entries: []string{uid(10)}, Move: true, Preview: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	objects.unavailable = true
	sendTransfer(t, h, in, 503, "attachment-store-unavailable")
	expect(t, call(h, "GET", moveToOther+path, ""), 404)
	expect(t, call(h, "GET", prefix+path, ""), 200)
	objects.unavailable = false
	sendTransfer(t, h, in, 200, "")
	if string(objects.data[workspaceKey(other, checksum(data))]) != data {
		t.Fatal("destination object missing")
	}
}

func TestObjectTransferReviewAfterNetwork(t *testing.T) {
	h := serve(t, t.TempDir())
	const data = "original"
	path := "/assets/" + checksum(data)
	expect(t, call(h, "PUT", prefix+path, data), 204)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
	in := transferRequest{RequestID: uid(81), Destination: other, Entries: []string{uid(10)}, Move: true, Preview: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	store := newMemoryObjects()
	h.objects = revokingPrivateStore{store, func() {
		expect(t, call(h, "POST", changes, op(2, document(10, 1, strings.Replace(rankedLine(20, "8"), "본문", "changed", 1)))), 200)
	}}
	sendTransfer(t, h, in, 409, "transfer-conflict")
	if len(store.data) != 1 {
		t.Fatal("missing staged remote object")
	}
	expect(t, call(h, "GET", moveToOther+path, ""), 404)
	if !strings.Contains(events(t, h, 1).Events[0].Payload, "changed") {
		t.Fatal("source edit lost")
	}
}
