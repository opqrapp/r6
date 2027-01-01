package main

import (
	"bytes"
	"context"
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"
)

type interruptedTransferStore struct {
	*memoryObjects
	cancel    context.CancelFunc
	waiting   chan struct{}
	completed atomic.Int32
}

func (m *interruptedTransferStore) Put(ctx context.Context, key string, src io.ReadSeeker, size int64, digest string) error {
	if digest == checksum("interrupted") && m.cancel != nil {
		close(m.waiting)
		<-ctx.Done()
		return ctx.Err()
	}
	if digest == checksum("completed") {
		m.completed.Add(1)
		select {
		case <-m.waiting:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	err := m.memoryObjects.Put(ctx, key, src, size, digest)
	if m.cancel != nil {
		m.cancel()
	}
	return err
}

func TestTransferResumeRequiresNewApproval(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
	dest := uid(501)
	sqlExec(t, db, "INSERT INTO workspaces VALUES(?,?,?,?,?)", dest, b.PersonalOrganizationID, "개인 자료", b.UserID, dest)
	inviteAndJoin(t, h, team.ID)
	contents := []string{"completed", "interrupted"}
	for _, data := range contents {
		expect(t, call(h, "PUT", prefix+"/assets/"+checksum(data), data), 204)
	}
	docs := op(1, document(10, 0, imageLine(20, contents[0], 0)), document(11, 0, imageLine(21, contents[1], 0)))
	expect(t, call(h, "POST", changes, withFiles(docs, contents...)), 200)
	expect(t, requestAs(h, otherToken, "POST", spaces+"/"+dest+"/changes", forAlias(op(1, folder(3)), dest)), 200)
	in := transferRequest{RequestID: uid(71), Destination: dest, Entries: []string{uid(10), uid(11)}, Preview: true}
	send := func(ctx context.Context, status int) transferResult {
		t.Helper()
		body, err := json.Marshal(in)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequestWithContext(ctx, "POST", prefix+"/transfers", bytes.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+otherToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		if ctx.Err() != nil {
			if w.Code == 200 {
				t.Fatal("cancelled transfer committed")
			}
			return transferResult{}
		}
		data := expect(t, w, status)
		var result transferResult
		if status == 200 && json.Unmarshal([]byte(data), &result) != nil {
			t.Fatal(data)
		}
		return result
	}
	approve := func() {
		t.Helper()
		in.Approval = "request"
		wait := send(t.Context(), 200)
		in.Approval = ""
		if wait.Approval != "pending" {
			t.Fatal(wait)
		}
		action := fmt.Sprintf(`{"id":%q,"action":"approve"}`, wait.ApprovalID)
		expect(t, call(h, "POST", prefix+"/transfer-approvals", action), 200)
	}
	in.Token = send(t.Context(), 200).Token
	in.Preview = false
	approve()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	store := &interruptedTransferStore{memoryObjects: newMemoryObjects(), cancel: cancel, waiting: make(chan struct{})}
	h.objects = store
	// Restoring a missing source must restart authorization before consuming the grant.
	store.data[workspaceKey(ws, checksum(contents[0]))] = []byte(contents[0])
	if err := os.Remove(filepath.Join(h.root, ws, "assets", checksum(contents[0]))); err != nil {
		t.Fatal(err)
	}
	send(ctx, 200)
	if ctx.Err() != context.Canceled || len(store.data) != 2 {
		t.Fatal("expected parallel uploads with one completed PUT", ctx.Err())
	}
	store.cancel = nil
	for _, data := range contents {
		expect(t, requestAs(h, otherToken, "GET", spaces+"/"+dest+"/assets/"+checksum(data), ""), 404)
	}
	send(t.Context(), 403)
	approve()
	send(t.Context(), 200)
	if store.completed.Load() != 1 || len(store.data) != 3 {
		t.Fatal("retry did not resume the interrupted upload")
	}
	for _, data := range contents {
		expect(t, requestAs(h, otherToken, "GET", spaces+"/"+dest+"/assets/"+checksum(data), ""), 200)
	}
}

func TestTransferUploadProgressScope(t *testing.T) {
	var cache transferUploadCache
	files := transferFiles{{target: checksum("a"), size: 1}}
	cache.progress(ws, files)[0].Store(true)
	if cache.progress(other, files)[0].Load() {
		t.Fatal("reused another workspace's object")
	}
	files[0].size = 2
	if cache.progress(ws, files)[0].Load() {
		t.Fatal("ignored size")
	}
	files[0] = transferFile{target: checksum("b"), size: 1}
	if cache.progress(ws, files)[0].Load() {
		t.Fatal("ignored digest")
	}
}

func TestTransferRepairsCorruptSource(t *testing.T) {
	h := serve(t, t.TempDir())
	store := newMemoryObjects()
	h.objects = store
	const data = "original"
	digest := checksum(data)
	expect(t, call(h, "PUT", prefix+"/assets/"+digest, data), 204)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
	in := transferRequest{RequestID: uid(81), Destination: other, Entries: []string{uid(10)}, Preview: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	if err := os.WriteFile(filepath.Join(h.root, ws, "assets", digest), []byte("tampered"), 0600); err != nil {
		t.Fatal(err)
	}
	sendTransfer(t, h, in, 200, "")
	if string(store.data[workspaceKey(other, digest)]) != data {
		t.Fatal("destination object missing after source repair")
	}
}
