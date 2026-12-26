package main

import (
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

const (
	spaces     = "/v1/workspaces"
	thirdToken = "third-session-for-separate-account"
)

func sqlExec(t *testing.T, db *sql.DB, q string, args ...any) {
	t.Helper()
	if _, err := db.Exec(q, args...); err != nil {
		t.Fatal(err)
	}
}

func TestMembershipBoundsPublicationAndLegacyAccess(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	db := fixtureDB(t, h)
	shared := uid(901)
	sqlExec(t, db, "INSERT INTO organizations VALUES(?, '공동', NULL)", shared)
	for _, user := range []string{a.UserID, b.UserID} {
		sqlExec(t, db, "INSERT INTO memberships VALUES(?,?,'admin')", user, shared)
	}
	sqlExec(t, db, "UPDATE workspaces SET organization_id=? WHERE id=?", shared, ws)
	sqlExec(t, db, "INSERT INTO legacy_bindings VALUES('dev',?,?,?)", ws, ws, a.UserID)
	expect(t, call(h, "POST", strings.Replace(changes, ws, other, 1), strings.ReplaceAll(seed, ws, other)), 200)
	asset := prefix + "/assets/" + checksum("raw")
	expect(t, call(h, "PUT", asset, "raw"), 204)
	denied := func(token string) {
		t.Helper()
		for _, test := range []struct{ method, path, body string }{
			{"GET", prefix, ""}, {"GET", changes + "?wait=20", ""}, {"HEAD", changes, ""}, {"POST", changes, seed},
			{"HEAD", asset, ""}, {"GET", asset, ""}, {"PUT", asset, "raw"},
		} {
			raw := expect(t, requestAs(h, token, test.method, test.path, test.body), 404)
			if strings.Contains(raw, ws) {
				t.Fatal("workspace leaked in error")
			}
		}
		if raw := expect(t, requestAs(h, token, "GET", spaces, ""), 200); raw != `{"workspaces":[]}` {
			t.Fatal(raw)
		}
	}
	denied(otherToken)
	expect(t, call(h, "POST", changes, seed), 200)
	denied(thirdToken)
	expect(t, requestAs(h, thirdToken, "GET", spaces+"?organization="+shared, ""), 404)
	for _, token := range []string{testToken, otherToken} {
		var w catalog.Workspace
		raw := expect(t, requestAs(h, token, "GET", prefix, ""), 200)
		if err := json.Unmarshal([]byte(raw), &w); err != nil || !w.Published || w.CanMigrateLocalV2 != (token == testToken) {
			t.Fatalf("bad migration flag %s", raw)
		}
		list := expect(t, requestAs(h, token, "GET", spaces+"?organization="+shared, ""), 200)
		if !strings.Contains(list, ws) || strings.Contains(list, other) {
			t.Fatal(list)
		}
		if raw := expect(t, requestAs(h, token, "GET", asset, ""), 200); raw != "raw" {
			t.Fatal(raw)
		}
	}
	expect(t, requestAs(h, otherToken, "POST", changes, op(2, folder(2))), 200)
	sqlExec(t, db, "DELETE FROM memberships WHERE user_id=? AND organization_id=?", a.UserID, shared)
	expect(t, call(h, "GET", prefix, ""), 404)
}

func TestRegistrationAndCandidateCursor(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	a := login(t, h, "a", testToken)
	login(t, h, "b", otherToken)
	input := fmt.Sprintf(`{"organizationID":%q,"name":"개발 노트","requestID":%q}`, a.PersonalOrganizationID, uid(456))
	expect(t, requestAs(h, otherToken, "POST", spaces, input), 404)
	raw := expect(t, call(h, "POST", spaces, input), 200)
	var w catalog.Workspace
	if err := json.Unmarshal([]byte(raw), &w); err != nil || w.Published || !uuid.MatchString(w.ID) || w.OrganizationID != a.PersonalOrganizationID {
		t.Fatal(raw)
	}
	h = serve(t, dir)
	if got := expect(t, call(h, "POST", spaces, input), 200); got != raw {
		t.Fatal("retry created a second workspace")
	}
	expect(t, call(h, "POST", spaces, strings.Replace(input, "노트", "자료", 1)), 409)
	db := fixtureDB(t, h)
	for i := range catalog.PageSize {
		id := uid(i + 800)
		sqlExec(t, db, "INSERT INTO workspaces VALUES(?,?,?,?,?)", id, a.PersonalOrganizationID, "준비 중", a.UserID, id)
	}
	const last = "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"
	sqlExec(t, db, "INSERT INTO workspaces VALUES(?,?,?,?,?)", last, a.PersonalOrganizationID, "마지막", a.UserID, last)
	expect(t, call(h, "POST", strings.Replace(changes, ws, last, 1), strings.ReplaceAll(seed, ws, last)), 200)
	var out workspacePage
	raw = expect(t, call(h, "GET", spaces, ""), 200)
	if err := json.Unmarshal([]byte(raw), &out); err != nil || len(out.Workspaces) != 0 || out.NextCursor == "" {
		t.Fatal(raw)
	}
	raw = expect(t, call(h, "GET", spaces+"?after="+out.NextCursor, ""), 200)
	if !strings.Contains(raw, last) || strings.Contains(raw, "nextCursor") {
		t.Fatal(raw)
	}
	sqlExec(t, db, "DELETE FROM memberships WHERE user_id=?", a.UserID)
	expect(t, call(h, "POST", spaces, input), 404)
}

func TestLogoutDuringWorkspaceRegistration(t *testing.T) {
	h := serve(t, t.TempDir())
	team := createTeam(t, h)
	login(t, h, "a", otherToken)
	input := fmt.Sprintf(`{"organizationID":%q,"name":"자료","requestID":%q}`, team.ID, uid(457))
	finish := pendingUpload(t, h, testToken, "POST", spaces, input)
	expect(t, call(h, "DELETE", "/v1/session", ""), 204)
	finish(401)

	// An unpublished registration would block deletion from the other device.
	expect(t, requestAs(h, otherToken, "DELETE", organizationsPath+"/"+team.ID, ""), 204)
}

func TestRevocationDuringLongPoll(t *testing.T) {
	h := serve(t, t.TempDir())
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() { result <- call(h, "GET", changes+"?wait=20", "") }()
	dir := filepath.Join(h.root, ws)
	waitForSubscriber(t, h, dir)
	expect(t, call(h, "DELETE", "/v1/session", ""), 204)
	h.notify(dir)
	select {
	case response := <-result:
		expect(t, response, 401)
	case <-time.After(3 * time.Second):
		t.Fatal("poll did not return")
	}
	expect(t, call(h, "GET", "/v1/me", ""), 401)
}

func TestProbeKeyAndWorktreeIdentityNeverGrantAccess(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	t.Setenv("R6_SYNC_TOKEN", thirdToken)
	expect(t, requestAs(h, probeToken, "HEAD", "/internal/status", ""), 204)
	expect(t, requestAs(h, testToken, "HEAD", "/internal/status", ""), 401)
	expect(t, requestAs(h, probeToken, "GET", spaces, ""), 401)
	expect(t, requestAs(h, thirdToken, "GET", changes, ""), 401)
	if w := call(h, "HEAD", changes, ""); w.Header().Get("X-R6-Transfer-Active") != "" {
		t.Fatal("public probe status")
	}
	local, err := newHandler(dir, true)
	if err != nil {
		t.Fatal(err)
	}
	local.catalog = h.catalog
	local.worktreeKey = thirdToken
	expect(t, call(local, "GET", spaces, ""), 401)
	for path, status := range map[string]int{"/v1/me": 200, prefix: 200, changes: 404, prefix + "/assets/" + checksum("a"): 404} {
		r := httptest.NewRequest("GET", path, nil)
		r.Header.Set("X-R6-Worktree", thirdToken)
		r.Header.Set("Authorization", "Bearer "+testToken)
		w := httptest.NewRecorder()
		local.ServeHTTP(w, r)
		expect(t, w, status)
	}
}

func TestQuotaReservationAndRetry(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	asset := prefix + "/assets/" + checksum("one")
	for range 2 {
		expect(t, call(h, "PUT", asset, "one"), 204)
		expect(t, call(h, "POST", changes, seed), 200)
	}
	used := int64(len(seed) + 3)
	if got := h.quota.usage[a.PersonalOrganizationID].used; got != used {
		t.Fatalf("duplicate billed: %d", got)
	}
	if got, err := h.countBytes(t.Context(), a.PersonalOrganizationID); err != nil || got != used {
		t.Fatalf("quota after restart: %d %v", got, err)
	}
	h.quota.usage[a.PersonalOrganizationID].used = maxOrganizationBytes - 3
	r := httptest.NewRequest("PUT", asset, nil)
	r.SetPathValue("workspace", ws)
	r = r.WithContext(withUser(r.Context(), a.UserID))
	release, err := h.reserveWrite(r, 3)
	if err != nil {
		t.Fatal(err)
	}
	defer release(0)
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum("two"), "two"), 507)
	expect(t, call(h, "POST", changes, op(2, folder(2))), 507)
	expect(t, call(h, "POST", changes, seed), 200)
}

func waitForSubscriber(t *testing.T, h *server, dir string) {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for {
		h.mu.Lock()
		watching := h.waiters[dir] != nil
		h.mu.Unlock()
		if watching {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("did not subscribe")
		}
		time.Sleep(time.Millisecond)
	}
}
