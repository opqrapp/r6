package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
)

func TestAttachmentMigrationKeepsPrivateAndPublishedVersions(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	owner := login(t, h, "a", testToken)
	data := "shared"
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum(data), data), 204)
	expect(t, call(h, "POST", changes, withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)), 200)
	id := uid(33)
	tab := tabsPath + "/" + id
	web := prefix + "/private-publications/" + id
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", privateArchiveFixture("old"))), 200)
	state := postForReaders(t, h, web, "")
	page := expect(t, readerRequest(h, "GET", state.Path, "", nil), 200)
	download := firstReaderDownload(t, page)
	raw := privateArchiveFixture("current")
	expect(t, call(h, "POST", tab, tabChange(70, 1, "write", raw)), 200)
	objects := newMemoryObjects()
	h.objects = objects
	lock, err := os.OpenFile(filepath.Join(dir, ".writer.lock"), os.O_RDWR|os.O_CREATE, 0600)
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		t.Fatal(err)
	}
	if h.syncAttachments(t.Context()) == nil || len(objects.data) != 0 {
		t.Fatal("migrated a live database")
	}
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_UN); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if err = h.syncAttachments(t.Context()); err != nil {
			t.Fatal(err)
		}
		if len(objects.data) != 3 || string(objects.data[workspaceKey(ws, checksum(data))]) != data {
			t.Fatal("missing objects")
		}
		for _, v := range []string{"old", "current"} {
			key, _ := privateAssetPaths(filepath.Join(h.root, ws), privateScope(ws, owner.UserID, id), checksum(v))
			if string(objects.data[key]) != v {
				t.Fatal("private object missing")
			}
			expect(t, call(h, "GET", prefix+"/assets/"+checksum(v), ""), 404)
		}
		if privateRead(t, h, tab) != raw || strings.Contains(privateRead(t, h, tab+"?assets=1"), "Y3VycmVudA==") {
			t.Fatal("archive changed")
		}
		if got := expect(t, readerRequest(h, "GET", download, "", nil), 200); got != "old" {
			t.Fatal(got)
		}
		if h.trafficReport().Routes[publishedFile].Sent == 0 {
			t.Fatal("missing reader traffic")
		}
	}
	if _, err := os.Stat(filepath.Join(h.root, ws, "assets", checksum(data))); err != nil {
		t.Fatal(err)
	}
}

func TestAttachmentMigrationRetry(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	tab := tabsPath + "/" + uid(35)
	raw := privateArchiveFixture("original")
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", raw)), 200)
	objects := newMemoryObjects()
	h.objects = objects
	objects.unavailable = true
	if err := h.syncAttachments(t.Context()); !errors.Is(err, errObjectUnavailable) {
		t.Fatal(err)
	}
	if privateRead(t, h, tab+"?assets=1") != raw {
		t.Fatal("failed migration changed the inline archive")
	}
	objects.unavailable = false
	if err := h.syncAttachments(t.Context()); err != nil {
		t.Fatal(err)
	}
	if privateRead(t, h, tab) != raw || privateRead(t, h, tab+"?assets=1") == raw {
		t.Fatal("migration lost data")
	}
}
