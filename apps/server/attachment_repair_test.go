package main

import (
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"testing"
)

type beforeRepair struct {
	objectStore
	change func()
}

func (b beforeRepair) Get(ctx context.Context, key string, dst io.Writer, size int64, digest string) error {
	b.change()
	return b.objectStore.Get(ctx, key, dst, size, digest)
}

func TestAttachmentRepairChecksWarmCopiesAndReaders(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	store := newMemoryObjects()
	h.objects = store
	const body = "legacy"
	digest := checksum(body)
	id := uid(75)
	tab := tabsPath + "/" + id
	web := prefix + "/private-publications/" + id
	path := prefix + "/assets/" + digest
	expect(t, call(h, "PUT", path, body), 204)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, body, 0))), body)), 200)
	raw := privateArchiveFixture(body)
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", raw)), 200)
	state := postForReaders(t, h, web, "")
	page := expect(t, readerRequest(h, "GET", state.Path, "", nil), 200)
	download := firstReaderDownload(t, page)
	dir := filepath.Join(h.root, ws)
	_, private := privateAssetPaths(dir, privateScope(ws, owner.UserID, id), digest)
	corrupt := func(path string) {
		t.Helper()
		if err := os.WriteFile(path, []byte("wrong!"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	corrupt(filepath.Join(dir, "assets", digest))
	if got := expect(t, call(h, "GET", path, ""), 200); got != body {
		t.Fatal(got)
	}
	corrupt(private)
	if got := expect(t, call(h, "GET", tab+"/assets/"+digest, ""), 200); got != body {
		t.Fatal(got)
	}
	corrupt(private)
	if got := expect(t, readerRequest(h, "GET", download, "", nil), 200); got != body {
		t.Fatal(got)
	}
	corrupt(private)
	if got := privateRead(t, h, tab); got != raw {
		t.Fatal("inline mismatch")
	}
	corrupt(private)
	expect(t, call(h, "POST", tab, tabChange(70, 1, "write", raw)), 200)
	if got, err := os.ReadFile(private); err != nil || string(got) != body {
		t.Fatal("failed to replace corrupt copy", err)
	}

	corrupt(private)
	h.objects = beforeRepair{store, func() {
		webManagement(t, h, web, fmt.Sprintf(`{"action":"stop","version":%q}`, state.Version))
	}}
	expect(t, readerRequest(h, "GET", download, "", nil), 404)
	corrupt(private)
	h.objects = beforeRepair{store, func() {
		expect(t, call(h, "DELETE", "/v1/session", ""), 204)
	}}
	expect(t, call(h, "GET", tab+"/assets/"+digest, ""), 401)
}

func TestWorkspaceRepairRechecksSession(t *testing.T) {
	h := serve(t, t.TempDir())
	store := newMemoryObjects()
	h.objects = store
	const data = "a file"
	digest := checksum(data)
	path := prefix + "/assets/" + digest
	expect(t, call(h, "PUT", path, data), 204)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)), 200)
	if err := os.Remove(filepath.Join(h.root, ws, "assets", digest)); err != nil {
		t.Fatal(err)
	}
	h.objects = beforeRepair{store, func() {
		expect(t, call(h, "DELETE", "/v1/session", ""), 204)
	}}
	expect(t, call(h, "GET", path, ""), 401)
}
