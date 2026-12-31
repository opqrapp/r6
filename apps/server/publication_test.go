package main

import (
	"database/sql"
	"encoding/json/v2"
	"errors"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func webManagement(t *testing.T, h *server, path, body string) publicationState {
	t.Helper()
	method := "GET"
	if body != "" {
		method = "PUT"
	}
	raw := expect(t, call(h, method, path, body), 200)
	var state publicationState
	if err := json.Unmarshal([]byte(raw), &state, json.RejectUnknownMembers(true)); err != nil || strings.Contains(raw, `"bytes"`) {
		t.Fatalf("management response %.200s: %v", raw, err)
	}
	return state
}

func webCreate(source string) string {
	return fmt.Sprintf(`{"action":"create","version":"","source":%q,"duration":3600}`, source)
}

func requireUnpublished(t *testing.T, h *server, state publicationState) {
	t.Helper()
	_, err := h.publicPage(t.Context(), strings.TrimPrefix(state.Path, "/p/"), false)
	if !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("still available: %v", err)
	}
}

func TestPublicationLifecycle(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "초안")))), 200)
	path := prefix + "/publications/" + uid(10)
	preview := path + "?preview=1"
	basic := webManagement(t, h, path, "")
	if basic != (publicationState{}) {
		t.Fatal(basic)
	}
	first := webManagement(t, h, preview, "")
	if first.Current == nil || first.Current.Revision != uid(1) || first.Posted != nil {
		t.Fatal(first)
	}
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "공개")))), 200)
	expect(t, call(h, "PUT", path, webCreate(first.Current.Source)), 409)
	current := webManagement(t, h, preview, "").Current
	create := webCreate(current.Source)
	before := time.Now().Unix()
	posted := webManagement(t, h, path, create)
	token := strings.TrimPrefix(posted.Path, "/p/")
	if posted.Locked || posted.Version == "" || !hash.MatchString(token) || posted.ExpiresAt < before+3600 || posted.ExpiresAt > time.Now().Unix()+3600 {
		t.Fatal(posted)
	}
	expect(t, call(h, "PUT", path, create), 409)
	h = serve(t, root)
	if got := webManagement(t, h, path, ""); got != posted {
		t.Fatal("lost publication after restart", got)
	}
	expect(t, call(h, "POST", changes, op(3, document(10, 2, line(20, 0, "편집 중")))), 200)
	locked := webManagement(t, h, path, fmt.Sprintf(`{"action":"settings","version":%q,"password":"오늘만","expiresAt":0}`, posted.Version))
	if !locked.Locked || locked.Path != posted.Path || locked.Version == posted.Version || locked.ExpiresAt != 0 {
		t.Fatal(locked)
	}
	stale := fmt.Sprintf(`{"action":"stop","version":%q}`, posted.Version)
	expect(t, call(h, "PUT", path, stale), 409)
	page, err := h.publicPage(t.Context(), token, true)
	if err != nil || !verifyPublicPassword(page.Password, "오늘만") || verifyPublicPassword(page.Password, "오늘") || page.Snapshot.Source != current.Source {
		t.Fatal(err)
	}
	changed := webManagement(t, h, preview, "")
	if changed.Posted == nil || changed.Posted.Source != current.Source || changed.Current.Source == current.Source {
		t.Fatal(changed)
	}
	update := fmt.Sprintf(`{"action":"update","version":%q,"source":%q}`, locked.Version, changed.Current.Source)
	updated := webManagement(t, h, path, update)
	if !updated.Locked || updated.Path != posted.Path || updated.ExpiresAt != 0 || updated.Version == locked.Version {
		t.Fatal(updated)
	}
	if captured := webManagement(t, h, preview, ""); captured.Posted.Source != changed.Current.Source {
		t.Fatal(captured)
	}
	unlocked := webManagement(t, h, path, fmt.Sprintf(`{"action":"settings","version":%q,"password":""}`, updated.Version))
	if unlocked.Locked {
		t.Fatal("failed to remove password")
	}
	stopped := webManagement(t, h, path, fmt.Sprintf(`{"action":"stop","version":%q}`, unlocked.Version))
	if stopped != (publicationState{}) {
		t.Fatal(stopped)
	}
	requireUnpublished(t, h, posted)
	if next := webManagement(t, h, path, webCreate(changed.Current.Source)); next.Path == posted.Path {
		t.Fatal("reused revoked address")
	}
	requireUnpublished(t, h, posted)
	if len(events(t, h, 0).Events) != 3 {
		t.Fatal("posting wrote a document event")
	}
}

func TestPublicationManagementChecks(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "내용")))), 200)
	path := prefix + "/publications/" + uid(10)
	source := webManagement(t, h, path+"?preview=1", "").Current.Source
	body := webCreate(source)
	for _, option := range []string{`"duration":0`, `"duration":-1`, `"duration":9223372036854775807`, `"expiresAt":1`, `"expiresAt":-1`,
		`"expiresAt":42,"duration":60`, `"duration":90,"password":"   "`, `"duration":2,"unknown":false`} {
		expect(t, call(h, "PUT", path, strings.Replace(body, `"duration":3600`, option, 1)), 400)
	}
	expect(t, call(h, "GET", path+"?preview=2", ""), 400)
	expect(t, call(h, "PUT", path+"?preview=1", body), 400)
	expect(t, requestAs(h, "", "PUT", path, body), 401)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "editor")), 200)
	expect(t, requestAs(h, otherToken, "GET", path+"?preview=1", ""), 403)
	expect(t, requestAs(h, otherToken, "PUT", path, body), 403)
	responses := make(chan *httptest.ResponseRecorder, 2)
	for range 2 {
		go func() { responses <- call(h, "PUT", path, body) }()
	}
	first, second := <-responses, <-responses
	if second.Code == 200 {
		first, second = second, first
	}
	expect(t, first, 200)
	expect(t, second, 409)
	state := webManagement(t, h, path, "")
	expect(t, requestAs(h, otherToken, "PUT", path, fmt.Sprintf(`{"action":"stop","version":%q}`, state.Version)), 403)
}

func TestPublicationExpiryAndTrash(t *testing.T) {
	h := serve(t, t.TempDir())
	_ = defaultResult(t, call(h, "POST", defaultPath, ""))
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "원문")))), 200)
	path := prefix + "/publications/" + uid(10)
	source := webManagement(t, h, path+"?preview=1", "").Current.Source
	create := webCreate(source)
	org := login(t, h, "a", testToken).PersonalOrganizationID
	originalUsage := h.quota.usage[org].used
	first := webManagement(t, h, path, create)
	if h.quota.usage[org].used <= originalUsage {
		t.Fatal("new snapshot not accounted for")
	}
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, "UPDATE web_publications SET expires_at=?", time.Now().Unix())
	requireUnpublished(t, h, first)
	if got := webManagement(t, h, path, ""); got != (publicationState{}) {
		t.Fatal(got)
	}
	expect(t, call(h, "PUT", path, fmt.Sprintf(`{"action":"settings","version":%q,"expiresAt":0}`, first.Version)), 409)
	if h.quota.usage[org].used != originalUsage {
		t.Fatal("expiry did not free storage")
	}
	second := webManagement(t, h, path, create)
	requireUnpublished(t, h, first)
	expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
	requireUnpublished(t, h, second)
	if h.quota.usage[org].used != originalUsage {
		t.Fatal("trash did not free storage")
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false}`), 200)
	requireUnpublished(t, h, second)
	if got := webManagement(t, h, path, ""); got != (publicationState{}) {
		t.Fatal(got)
	}
	expect(t, call(h, "PUT", path, fmt.Sprintf(`{"action":"settings","version":%q,"expiresAt":0}`, second.Version)), 409)
	third := webManagement(t, h, path, create)
	requireUnpublished(t, h, second)
	sqlExec(t, db, "DELETE FROM entries WHERE id=?", uid(10))
	requireUnpublished(t, h, third)
}

func TestPrivatePublicationScopeAndQuota(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	sqlExec(t, fixtureDB(t, h), "INSERT INTO memberships VALUES(?,?,'admin')", b.UserID, a.PersonalOrganizationID)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "공동")))), 200)
	primary := defaultResult(t, call(h, "POST", defaultPath, ""))
	if primary.ID != ws || !primary.CanManage || !primary.IsDefault {
		t.Fatalf("own default workspace: %+v", primary)
	}
	path := prefix + "/private-publications/" + uid(10)
	tab := tabsPath + "/" + uid(10)
	archive := fmt.Sprintf(`{"name":"개인","isSaved":true,"comments":["비밀"],"rows":[{"id":%q,"depth":0,"content":[{"type":"file","asset_id":%q}]}],"files":[{"id":%q,"asset":{"hash":%q,"size":3,"format":"text/plain"},"bytes":"YWJj"}]}`, uid(20), uid(21), uid(21), checksum("abc"))
	expect(t, call(h, "POST", tab, tabChange(100, 0, "write", strings.Replace(archive, "true", "false", 1))), 200)
	expect(t, call(h, "GET", path+"?preview=1", ""), 400)
	expect(t, call(h, "POST", tab, tabChange(100, 1, "write", archive)), 200)
	source := webManagement(t, h, path+"?preview=1", "").Current
	if source.Title != "개인" || source.Revision != "2" || source.Files[checksum("abc")].Size != 3 {
		t.Fatal(source)
	}
	expect(t, requestAs(h, otherToken, "GET", path+"?preview=1", ""), 404)
	create := webCreate(source.Source)
	expect(t, requestAs(h, otherToken, "PUT", path, create), 404)
	checkQuota := func() {
		t.Helper()
		total, err := h.countBytes(t.Context(), a.PersonalOrganizationID)
		used := h.quota.usage[a.PersonalOrganizationID].used
		if err != nil || total != used {
			t.Fatalf("quota %d != %d: %v", total, used, err)
		}
	}
	checkQuota()
	state := webManagement(t, h, path, create)
	checkQuota()
	preview := webManagement(t, h, path+"?preview=1", "")
	if preview.Posted.Source != source.Source {
		t.Fatal(preview)
	}
	if normal := webManagement(t, h, prefix+"/publications/"+uid(10), ""); normal != (publicationState{}) {
		t.Fatal("private copy visible through normal route")
	}
	page, err := h.publicPage(t.Context(), strings.TrimPrefix(state.Path, "/p/"), true)
	if err != nil || string(page.Snapshot.Files[checksum("abc")].Bytes) != "abc" {
		t.Fatal(err)
	}
	expect(t, call(h, "POST", tab, tabChange(100, 2, "close", "")), 200)
	requireUnpublished(t, h, state)
	checkQuota()
}

func TestPublicationFullStorageStillAllowsRevocation(t *testing.T) {
	h := serve(t, t.TempDir())
	org := login(t, h, "a", testToken).PersonalOrganizationID
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "내용")), document(11, 0, line(21, 0, "새 문서")))), 200)
	path := prefix + "/publications/" + uid(10)
	other := prefix + "/publications/" + uid(11)
	active := webManagement(t, h, path, webCreate(webManagement(t, h, path+"?preview=1", "").Current.Source))
	create := webCreate(webManagement(t, h, other+"?preview=1", "").Current.Source)
	h.quota.usage[org].used = maxOrganizationBytes
	expect(t, call(h, "PUT", other, create), 507)
	if state := webManagement(t, h, other, ""); state != (publicationState{}) {
		t.Fatal("failed write produced a publication")
	}
	webManagement(t, h, path, fmt.Sprintf(`{"action":"stop","version":%q}`, active.Version))
	requireUnpublished(t, h, active)
	if h.quota.usage[org].used >= maxOrganizationBytes {
		t.Fatal("revocation failed to refund quota")
	}
}

func TestArchivePrivatePublication(t *testing.T) {
	h := serve(t, t.TempDir())
	org := login(t, h, "a", testToken).PersonalOrganizationID
	expect(t, call(h, "POST", changes, op(1, document(11, 0, line(21, 0, "공동")))), 200)
	path := prefix + "/private-publications/" + uid(10)
	tab := tabsPath + "/" + uid(10)
	data := fmt.Sprintf(`{"name":"개인","isSaved":true,"rows":[{"id":%q,"depth":0,"content":[{"type":"text","text":"개인 자료"}]}]}`, uid(20))
	expect(t, call(h, "POST", tab, tabChange(100, 0, "write", data)), 200)
	source := webManagement(t, h, path+"?preview=1", "").Current
	state := webManagement(t, h, path, webCreate(source.Source))
	archived := strings.Replace(data, "{", fmt.Sprintf(`{"archived":%q,`, uid(1)), 1)
	expect(t, call(h, "POST", tab, tabChange(100, 1, "write", archived)), 200)
	requireUnpublished(t, h, state)
	expect(t, call(h, "GET", path+"?preview=1", ""), 400)
	expect(t, call(h, "POST", tab, tabChange(100, 2, "seal", "")), 409)
	expect(t, call(h, "POST", tab, tabChange(100, 2, "write", data)), 200)
	requireUnpublished(t, h, state)
	if total, err := h.countBytes(t.Context(), org); err != nil || total != h.quota.usage[org].used {
		t.Fatalf("quota after restoring private archive %d, %v", total, err)
	}
}

func TestArchivePrivatePublicationAtFullQuota(t *testing.T) {
	h := serve(t, t.TempDir())
	org := login(t, h, "a", testToken).PersonalOrganizationID
	expect(t, call(h, "POST", changes, seed), 200)
	path := prefix + "/private-publications/" + uid(10)
	tab := tabsPath + "/" + uid(10)
	data := fmt.Sprintf(`{"name":"개인","isSaved":true,"rows":[{"id":%q,"depth":0,"content":[{"type":"text","text":"내용"}]}]}`, uid(20))
	expect(t, call(h, "POST", tab, tabChange(100, 0, "write", data)), 200)
	usage := h.quota.usage[org]
	before := usage.used
	state := webManagement(t, h, path, webCreate(webManagement(t, h, path+"?preview=1", "").Current.Source))
	posted := usage.used - before
	archived := strings.Replace(data, "{", fmt.Sprintf(`{"archived":%q,`, uid(1)), 1)
	growth := int64(len(archived) - len(data))
	if posted <= growth {
		t.Fatal("test needs a larger publication than the archive marker")
	}
	usage.used = maxOrganizationBytes
	// The write exceeds even the reclaimed bytes by one. Both changes roll back.
	tooLarge := archived + strings.Repeat(" ", int(posted-growth+1))
	expect(t, call(h, "POST", tab, tabChange(100, 1, "write", tooLarge)), 507)
	if got := webManagement(t, h, path, ""); got.Path != state.Path || usage.used != maxOrganizationBytes {
		t.Fatal("failed archive removed the link or refunded storage", got, usage)
	}
	request := tabChange(100, 1, "write", archived)
	for range 2 {
		expect(t, call(h, "POST", tab, request), 200)
		requireUnpublished(t, h, state)
		if usage.used != maxOrganizationBytes-posted+growth || usage.pending != 0 || h.quota.reserved != 0 {
			t.Fatal("wrong archive credit", usage)
		}
	}
}
