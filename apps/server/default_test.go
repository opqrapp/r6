package main

import (
	"encoding/json/v2"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/synctest"

	"r6/server/internal/catalog"
)

const defaultPath = "/v1/workspaces/default"

func defaultResult(t *testing.T, w *httptest.ResponseRecorder) catalog.Workspace {
	t.Helper()
	body := expect(t, w, 200)
	var space catalog.Workspace
	if err := json.Unmarshal([]byte(body), &space); err != nil || !uuid.MatchString(space.ID) {
		t.Fatalf("invalid default workspace %s: %v", body, err)
	}
	return space
}

func TestPersonalWorkspaceConcurrentCreation(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	a := login(t, h, "a", otherToken)
	responses := make(chan *httptest.ResponseRecorder, 2)
	for _, token := range []string{testToken, otherToken} {
		go func() { responses <- requestAs(h, token, "POST", defaultPath, "") }()
	}
	first := defaultResult(t, <-responses)
	second := defaultResult(t, <-responses)
	if first != second || !first.Published || first.Name != "내 작업 공간" || first.OrganizationID != a.PersonalOrganizationID || first.ID == ws || first.ID == other {
		t.Fatalf("wrong default: %+v / %+v", first, second)
	}
	var count int
	if err := fixtureDB(t, h).QueryRow("SELECT count(*) FROM workspaces").Scan(&count); err != nil || count != 3 {
		t.Fatalf("expected two original registrations and one new workspace, got %d: %v", count, err)
	}
	path := spaces + "/" + first.ID + "/changes"
	var events page
	raw := expect(t, requestAs(h, otherToken, "GET", path, ""), 200)
	if err := json.Unmarshal([]byte(raw), &events); err != nil || len(events.Events) != 1 || events.Events[0].Seq != 1 || events.HasMore {
		t.Fatal(raw)
	}
	e := events.Events[0]
	op, err := parse([]byte(e.Payload), first.ID)
	if err != nil || !*op.Seed || len(op.Changes) != 1 || e.Digest != checksum(e.Payload) {
		t.Fatal(raw)
	}
	doc := op.Changes[0]
	if doc.Kind != "document" || doc.Name != "스페이서 소개" || len(doc.Rows) != 7 ||
		doc.Rows[1].Parent == nil || *doc.Rows[1].Parent != doc.Rows[0].ID ||
		!strings.Contains(string(doc.Rows[0].Content), "스페이서에 오신 것을 환영합니다.") {
		t.Fatal(raw)
	}
	// A draft that existed before the default may still finish on another Mac.
	expect(t, call(h, "POST", changes, seed), 200)
	restarted := serve(t, dir)
	if got := defaultResult(t, call(restarted, "POST", defaultPath, "")); got != first {
		t.Fatalf("default changed after restart: %+v", got)
	}
	if got := expect(t, call(restarted, "GET", path, ""), 200); got != raw {
		t.Fatal("seed replay changed")
	}
}

func TestLogoutWhileWaitingForPersonalWorkspace(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		h := serve(t, t.TempDir())
		for range cap(h.slots) {
			h.slots <- struct{}{}
		}
		result := make(chan *httptest.ResponseRecorder, 1)
		go func() { result <- call(h, "POST", defaultPath, "") }()
		synctest.Wait()
		expect(t, call(h, "DELETE", "/v1/session", ""), 204)
		for range cap(h.slots) {
			h.release()
		}
		expect(t, <-result, 401)
		var count int
		err := fixtureDB(t, h).QueryRow("SELECT count(*) FROM workspaces WHERE id NOT IN (?,?)", ws, other).Scan(&count)
		if err != nil || count != 0 {
			t.Fatal("unexpected registration after logout", count, err)
		}
	})
}

func TestPersonalWorkspaceReusesFirstPublished(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	db := fixtureDB(t, h)
	sqlExec(t, db, "INSERT INTO memberships VALUES(?,?,'admin')", b.UserID, a.PersonalOrganizationID)
	sqlExec(t, db, "UPDATE workspaces SET name=? WHERE id=?", "나의 워크스페이스", other)
	path := strings.Replace(changes, ws, other, 1)
	expect(t, call(h, "POST", path, strings.ReplaceAll(seed, ws, other)), 200)
	if got := defaultResult(t, call(h, "POST", defaultPath, "")); got.ID != other || !got.Published || got.Name != "나의 워크스페이스" {
		t.Fatal(got)
	}
	if len(events(t, h, 0).Events) != 0 {
		t.Fatal("unpublished work was overwritten")
	}
	if got := defaultResult(t, requestAs(h, otherToken, "POST", defaultPath, "")); got.OrganizationID != b.PersonalOrganizationID || got.ID == other {
		t.Fatal(got)
	}
	sqlExec(t, db, "DELETE FROM memberships WHERE user_id=? AND organization_id=?", b.UserID, b.PersonalOrganizationID)
	expect(t, requestAs(h, otherToken, "POST", defaultPath, ""), 404)
	expect(t, requestAs(h, "", "POST", defaultPath, ""), 401)
	expect(t, call(h, "POST", defaultPath, "{}"), 400)
	expect(t, call(h, "POST", defaultPath+"?organization="+b.PersonalOrganizationID, ""), 400)
}

func TestPersonalWorkspaceRecoversInterruptedSeed(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	a := login(t, h, "a", testToken)
	h.quota.usage = map[string]*usage{a.PersonalOrganizationID: {used: maxOrganizationBytes}}
	expect(t, call(h, "POST", defaultPath, ""), 507)
	var id string
	if err := fixtureDB(t, h).QueryRow("SELECT id FROM workspaces WHERE id NOT IN (?,?)", ws, other).Scan(&id); err != nil {
		t.Fatal(err)
	}
	if got := defaultResult(t, call(serve(t, dir), "POST", defaultPath, "")); got.ID != id || !got.Published {
		t.Fatal(got)
	}
}

func TestLocalDefaultDoesNotPublish(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	local, err := newHandler(dir, true)
	if err != nil {
		t.Fatal(err)
	}
	local.catalog = h.catalog
	if got := defaultResult(t, call(local, "POST", defaultPath, "")); got.ID != ws || got.Published {
		t.Fatal(got)
	}
	b := login(t, h, "b", otherToken)
	first := defaultResult(t, requestAs(local, otherToken, "POST", defaultPath, ""))
	second := defaultResult(t, requestAs(local, otherToken, "POST", defaultPath, ""))
	if first != second || first.Published || first.Name != "내 작업 공간" || first.OrganizationID != b.PersonalOrganizationID {
		t.Fatalf("invalid local default %+v / %+v", first, second)
	}
	expect(t, requestAs(local, otherToken, "GET", spaces+"/"+first.ID+"/changes", ""), 404)
}
