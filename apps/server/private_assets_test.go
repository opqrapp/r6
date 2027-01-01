package main

import (
	"context"
	"encoding/base64"
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"r6/server/internal/privatetabs"
)

func privateArchiveFixture(body string) string {
	return fmt.Sprintf(`{"name":"개인","isSaved":true,
		"rows":[{"id":%q,"depth":0,"content":[{"type":"file","asset_id":%q,"name":"원본"}]}],
		"files":[{"id":%q,"bytes" : "%s" , "asset":{"hash":%q,"size":%d,"format":"text/plain"}}]}`,
		uid(20), uid(21), uid(21), base64.StdEncoding.EncodeToString([]byte(body)), checksum(body), len(body))
}

func privateRead(t *testing.T, h *server, path string) string {
	t.Helper()
	var out privatetabs.Snapshot
	raw := expect(t, call(h, "GET", path, ""), 200)
	if err := json.Unmarshal([]byte(raw), &out); err != nil {
		t.Fatal(err)
	}
	return string(out.Data)
}

func TestPrivateObjectsRoundTrip(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	viewer := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(viewer.Email, "viewer")), 200)
	tab := tabsPath + "/" + uid(12)
	compact := tab + "?assets=1"
	body := strings.Repeat("\xff", 4096)
	inline := privateArchiveFixture(body)
	metadata := strings.Replace(inline, base64.StdEncoding.EncodeToString([]byte(body)), "", 1)
	url := tab + "/assets/" + checksum(body)
	expect(t, call(h, "HEAD", tabsPath, ""), 404)
	h.objects = newMemoryObjects()
	expect(t, call(h, "HEAD", tabsPath, ""), 200)
	list := httptest.NewRequest("POST", tabsPath, strings.NewReader(fmt.Sprintf(`{"clientID":%q,"open":[]}`, uid(70))))
	list.Header.Set("Authorization", "Bearer "+testToken)
	list.Header.Set("X-Private-Assets", "1")
	w := httptest.NewRecorder()
	h.ServeHTTP(w, list)
	if !strings.Contains(expect(t, w, 200), `"privateAssets":true`) {
		t.Fatal("missing capability")
	}
	expect(t, call(h, "HEAD", url, ""), 404)
	expect(t, call(h, "POST", compact, tabChange(70, 0, "write", metadata)), 409)
	expect(t, call(h, "PUT", url, "bad"), 400)
	expect(t, call(h, "PUT", url, body), 204)
	expect(t, call(h, "HEAD", url, ""), 200)
	expect(t, call(h, "GET", url, ""), 404)
	expect(t, requestAs(h, otherToken, "GET", url, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", compact, tabChange(70, 0, "write", metadata)), 409)
	expect(t, call(h, "GET", strings.Replace(url, uid(12), uid(13), 1), ""), 404)
	expect(t, call(h, "GET", prefix+"/assets/"+checksum(body), ""), 404)
	expect(t, call(h, "POST", compact, tabChange(70, 0, "write", metadata)), 200)
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", inline)), 200)
	if privateRead(t, h, compact) != metadata || privateRead(t, h, tab) != inline {
		t.Fatal("changed wire digest")
	}
	dir := filepath.Join(h.root, ws)
	db, err := existingDB(t.Context(), dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var raw []byte
	if err = db.QueryRow("SELECT data FROM private_tabs WHERE id=?", uid(12)).Scan(&raw); err != nil || len(raw) >= len(inline) || !strings.Contains(string(raw), privateMarker) {
		t.Fatal("expected detached metadata", err)
	}
	expect(t, call(h, "POST", compact, tabChange(70, 1, "write", string(raw))), 400)
	_, path := privateAssetPaths(dir, privateScope(ws, owner.UserID, uid(12)), checksum(body))
	if err = os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if got := expect(t, call(h, "GET", url, ""), 200); got != body {
		t.Fatal("restore")
	}
	expect(t, requestAs(h, otherToken, "PUT", url, body), 204)
	expect(t, requestAs(h, otherToken, "POST", compact, tabChange(70, 0, "write", metadata)), 200)
	if used, err := h.countBytes(t.Context(), owner.PersonalOrganizationID); err != nil || used != h.quota.usage[owner.PersonalOrganizationID].used {
		t.Fatalf("quota %d %+v %v", used, h.quota.usage[owner.PersonalOrganizationID], err)
	}
	h.objects = nil
	if privateRead(t, h, tab) != inline {
		t.Fatal("disabled R2 broke legacy GET")
	}
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", inline)), 200)
	expect(t, call(h, "POST", tab, tabChange(70, 1, "write", inline)), 200)
}

func TestPrivateObjectsEditionAndTransfer(t *testing.T) {
	h := serve(t, t.TempDir())
	h.objects = newMemoryObjects()
	owner := login(t, h, "a", testToken)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
	id := uid(32)
	tab := tabsPath + "/" + id
	web := prefix + "/private-publications/" + id
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", privateArchiveFixture("published"))), 200)
	state := postForReaders(t, h, web, "")
	page := expect(t, readerRequest(h, "GET", state.Path, "", nil), 200)
	download := firstReaderDownload(t, page)
	if strings.Contains(page, "privateScope") || strings.Contains(page, checksum("published")) {
		t.Fatal("reader disclosed assets")
	}
	expect(t, call(h, "POST", tab, tabChange(70, 1, "write", privateArchiveFixture("later"))), 200)
	_, path := privateAssetPaths(filepath.Join(h.root, ws), privateScope(ws, owner.UserID, id), checksum("published"))
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if got := expect(t, readerRequest(h, "GET", download, "", nil), 200); got != "published" {
		t.Fatal(got)
	}
	expect(t, call(h, "GET", prefix+"/assets/"+checksum("published"), ""), 404)
	expect(t, call(h, "GET", tab+"/assets/"+checksum("published"), ""), 404)
	webManagement(t, h, web, fmt.Sprintf(`{"action":"stop","version":%q}`, state.Version))
	for i, move := range []bool{false, true} {
		in := transferRequest{RequestID: uid(80 + i), Destination: other, Entries: []string{id}, Private: map[string]int64{id: 2}, Preview: true, Move: move}
		in.Token = sendTransfer(t, h, in, 200, "").Token
		in.Preview = false
		sendTransfer(t, h, in, 200, "")
		if got := expect(t, call(h, "GET", moveToOther+"/assets/"+checksum("later"), ""), 200); got != "later" {
			t.Fatal(got)
		}
	}
	expect(t, call(h, "GET", tab, ""), 410)
	expect(t, call(h, "GET", tab+"/assets/"+checksum("later"), ""), 404)
}

type revokingPrivateStore struct {
	objectStore
	revoke func()
}

func (r revokingPrivateStore) Put(ctx context.Context, key string, src io.ReadSeeker, size int64, digest string) error {
	r.revoke()
	return r.objectStore.Put(ctx, key, src, size, digest)
}

func TestPrivateObjectsRevocationDuringUpload(t *testing.T) {
	h := serve(t, t.TempDir())
	viewer := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(viewer.Email, "viewer")), 200)
	h.objects = revokingPrivateStore{newMemoryObjects(), func() {
		expect(t, call(h, "DELETE", collaboratorsPath+"/"+viewer.UserID, ""), 200)
	}}
	url := tabsPath + "/" + uid(42) + "/assets/" + checksum("data")
	expect(t, requestAs(h, otherToken, "PUT", url, "data"), 404)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(viewer.Email, "viewer")), 200)
	expect(t, requestAs(h, otherToken, "GET", url, ""), 404)
}

func TestPrivateObjectsFailuresAndEmptyFile(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	store := newMemoryObjects()
	h.objects = store
	tab := tabsPath + "/" + uid(13)
	path := tab + "/assets/" + checksum("abc")
	store.unavailable = true
	expect(t, call(h, "PUT", path, "abc"), 503)
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", privateArchiveFixture("abc"))), 503)
	expect(t, call(h, "HEAD", path, ""), 404)
	expect(t, call(h, "GET", tab, ""), 404)
	store.unavailable = false
	for _, invalid := range []string{
		strings.Replace(privateArchiveFixture("a"), "YQ==", "AAAA", 1),
		strings.Replace(privateArchiveFixture("a"), "YQ==", privateMarker, 1),
		`{"files":[null]}`,
	} {
		expect(t, call(h, "POST", tab, tabChange(70, 0, "write", invalid)), 400)
	}
	empty := privateArchiveFixture("")
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", empty)), 200)
	if privateRead(t, h, tab) != empty {
		t.Fatal("empty original")
	}
	expect(t, call(h, "HEAD", tab+"/assets/"+checksum(""), ""), 200)
	oversize := strings.Replace(empty, `"size":0`, `"size":67108864`, 1)
	expect(t, call(h, "POST", tab+"?assets=1", tabChange(70, 1, "write", oversize)), 413)
	expect(t, call(h, "POST", tab, tabChange(70, 1, "write", privateArchiveFixture("abc"))), 200)
	expect(t, call(h, "GET", path, ""), 200)
	expect(t, call(h, "POST", tab, tabChange(70, 2, "close", "")), 200)
	expect(t, call(h, "GET", path, ""), 404)
}

func TestPrivateObjectsPublishBeforeMigration(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	expect(t, call(h, "POST", changes, seed), 200)
	id := uid(75)
	tab := tabsPath + "/" + id
	web := prefix + "/private-publications/" + id
	inline := privateArchiveFixture("legacy")
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", inline)), 200)
	store := newMemoryObjects()
	h.objects = store
	store.unavailable = true
	preview := readerManage(t, h, web, "")
	create := webCreate(preview.Current.Source)
	expect(t, call(h, "PUT", web, create), 503)
	store.unavailable = false
	state := readerManage(t, h, web, create)
	page, err := h.publicPage(t.Context(), strings.TrimPrefix(state.Path, "/p/"), true)
	if err != nil {
		t.Fatal(err)
	}
	item := page.Snapshot.Files[checksum("legacy")]
	if item.Bytes != nil || item.PrivateScope != privateScope(ws, owner.UserID, id) || privateRead(t, h, tab) != inline {
		t.Fatal("unmigrated edition")
	}
	if used, err := h.countBytes(t.Context(), owner.PersonalOrganizationID); err != nil || used != h.quota.usage[owner.PersonalOrganizationID].used {
		t.Fatalf("quota %d %+v %v", used, h.quota.usage[owner.PersonalOrganizationID], err)
	}
}
