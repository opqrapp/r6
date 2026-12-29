package main

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func viewRequest(h *server, token, workspace, location string, modes ...string) *httptest.ResponseRecorder {
	req := httptest.NewRequest("POST", spaces+"/"+workspace+"/presence", strings.NewReader(location))
	req.Header.Set("Authorization", "Bearer "+token)
	for _, mode := range modes {
		req.Header.Add("X-R6-View", mode)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w
}

func TestExplicitDocumentOpens(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	b := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")), document(11, 0, rankedLine(21, "8")))), 200)
	owner := presenceJSON(1, 10, 20, "viewing")
	peer := presenceJSON(2, 10, 20, "viewing")
	otherDoc := presenceJSON(4, 11, 21, "viewing")
	list := func() presencePage {
		t.Helper()
		p := presenceResponse(t, viewRequest(h, testToken, ws, owner, "list"))
		if p.Viewers == nil || p.Seq != 1 {
			t.Fatal("missing list or changed document sequence", p)
		}
		return p
	}
	expect(t, viewRequest(h, testToken, ws, owner, "invalid"), 400)
	expect(t, viewRequest(h, testToken, ws, owner, "list", "open"), 400)
	expect(t, viewRequest(h, testToken, ws, presenceJSON(1, 99, 99, "viewing"), "open"), 404)
	expect(t, viewRequest(h, testToken, ws, owner, "open"), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	alias := guestWorkspace(t, h, otherToken).ID
	expect(t, viewRequest(h, otherToken, alias, otherDoc, "open"), 404)
	expect(t, viewRequest(h, otherToken, ws, peer, "open"), 404)
	expect(t, viewRequest(h, otherToken, alias, owner, "open"), 409)
	if p := presenceResponse(t, viewRequest(h, otherToken, alias, peer)); p.Viewers != nil {
		t.Fatal("legacy exchanges must not return a viewer list", p)
	}
	expect(t, viewRequest(h, otherToken, alias, peer, "list"), 200)
	expect(t, viewRequest(h, otherToken, alias, presenceJSON(2, 10, 20, "idle"), "open"), 200)
	db := fixtureDB(t, h)
	var count int
	if err := db.QueryRow("SELECT count(*) FROM document_views").Scan(&count); err != nil || count != 0 {
		t.Fatal("stored a private, invalid, legacy, list or idle visit", count, err)
	}
	if p := list(); len(p.Viewers) != 0 || len(p.Participants) != 1 {
		t.Fatal("live idle window appeared in history", p)
	}
	start := time.Now().Unix()
	if p := presenceResponse(t, viewRequest(h, otherToken, alias, peer, "open")); p.Viewers != nil {
		t.Fatal("viewer learned the historical roster", p)
	}
	p := list()
	if len(p.Viewers) != 1 || p.Viewers[0].Email != b.Email || p.Viewers[0].UserID != b.UserID ||
		p.Viewers[0].OpenedAt < start || p.Viewers[0].OpenedAt > time.Now().Unix() {
		t.Fatal("wrong viewer or opening time", p)
	}
	previous := time.Now().Add(-time.Hour).Unix()
	sqlExec(t, db, "UPDATE document_views SET opened_at=?", previous)
	expect(t, viewRequest(h, otherToken, alias, peer), 200)
	expect(t, viewRequest(h, otherToken, alias, peer, "list"), 200)
	if got := list().Viewers; len(got) != 1 || got[0].OpenedAt != previous {
		t.Fatal("heartbeat or list refreshed opening time", got)
	}
	second := presenceJSON(3, 10, 20, "editing")
	expect(t, viewRequest(h, otherToken, alias, second, "open"), 200)
	if p := list(); len(p.Participants) != 2 || len(p.Viewers) != 1 || p.Viewers[0].OpenedAt <= previous {
		t.Fatal("windows must share one latest visit", p)
	}
	if p := presenceResponse(t, viewRequest(h, testToken, ws, otherDoc, "list")); len(p.Viewers) != 0 {
		t.Fatal("history leaked to another document", p)
	}
	h = serve(t, root)
	if p := list(); len(p.Participants) != 0 || len(p.Viewers) != 1 {
		t.Fatal("only the visit should survive restart", p)
	}
	sqlExec(t, db, "UPDATE document_views SET opened_at=unixepoch('now','-28 days')")
	if got := list().Viewers; len(got) != 0 {
		t.Fatal("expired visit remained visible", got)
	}
	expect(t, viewRequest(h, testToken, ws, owner, "open"), 200)
	if err := db.QueryRow("SELECT count(*) FROM document_views WHERE user_id=?", b.UserID).Scan(&count); err != nil || count != 0 {
		t.Fatal("expired records not collected", count, err)
	}
}

func TestViewHistoryGrantBoundary(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(c.Email, "editor")), 200)
	owner := presenceJSON(1, 10, 20, "viewing")
	peer := presenceJSON(2, 10, 20, "viewing")
	third := presenceJSON(3, 10, 20, "viewing")
	expect(t, viewRequest(h, testToken, ws, owner, "open"), 200)
	expect(t, viewRequest(h, thirdToken, ws, third, "open"), 200)
	share := func() string {
		t.Helper()
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
		alias := guestWorkspace(t, h, otherToken).ID
		if p := presenceResponse(t, viewRequest(h, otherToken, alias, peer, "list")); p.Viewers == nil || len(p.Viewers) != 0 {
			t.Fatal("new editor saw pre-invitation visits", p)
		}
		return alias
	}
	alias := share()
	expect(t, viewRequest(h, testToken, ws, owner, "open"), 200)
	if p := presenceResponse(t, viewRequest(h, otherToken, alias, peer, "open")); len(p.Viewers) != 1 || p.Viewers[0].UserID != a.UserID {
		t.Fatal("editor should see only the owner's new visit, not their own", p)
	}
	list := func() presencePage {
		t.Helper()
		return presenceResponse(t, viewRequest(h, testToken, ws, owner, "list"))
	}
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE document_views SET opened_at=unixepoch('now','-1 hour') WHERE user_id=?", b.UserID)
	if got := list().Viewers; len(got) != 2 || got[0].UserID != c.UserID || got[1].UserID != b.UserID {
		t.Fatal("not sorted by last open", got)
	}
	sqlExec(t, db, "UPDATE document_views SET opened_at=unixepoch()")
	if got := list().Viewers; len(got) != 2 || got[0].UserID >= got[1].UserID {
		t.Fatal("unstable order for simultaneous visits", got)
	}
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	if p := presenceResponse(t, viewRequest(h, otherToken, alias, peer, "list")); p.Viewers != nil {
		t.Fatal("demoted editor still saw visits", p)
	}
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	expect(t, viewRequest(h, otherToken, alias, peer, "open"), 404)
	share()
	if got := list().Viewers; len(got) != 1 || got[0].UserID != c.UserID {
		t.Fatal("re-invitation resurrected a revoked visit", got)
	}
	expect(t, call(h, "DELETE", collaboratorsPath+"/"+c.UserID, ""), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(c.Email, "editor")), 200)
	if got := list().Viewers; len(got) != 0 {
		t.Fatal("workspace re-invitation restored an old visit", got)
	}
}

func TestViewHistoryMembershipBoundary(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=?", team.ID)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	inviteAndJoin(t, h, team.ID)
	owner := presenceJSON(1, 10, 20, "viewing")
	member := presenceJSON(2, 10, 20, "viewing")
	expect(t, viewRequest(h, testToken, ws, owner, "open"), 200)
	if p := presenceResponse(t, viewRequest(h, otherToken, ws, member, "open")); len(p.Viewers) != 1 {
		t.Fatal("organization member did not receive post-join history", p)
	}
	expect(t, call(h, "DELETE", organizationsPath+"/"+team.ID+"/members/"+b.UserID, ""), 200)
	expect(t, viewRequest(h, otherToken, ws, member, "list"), 404)
	inviteAndJoin(t, h, team.ID)
	for _, response := range []*httptest.ResponseRecorder{
		viewRequest(h, testToken, ws, owner, "list"), viewRequest(h, otherToken, ws, member, "list"),
	} {
		if got := presenceResponse(t, response).Viewers; got == nil || len(got) != 0 {
			t.Fatal("membership rejoin restored old history", got)
		}
	}
}

func TestViewHistoryResponseLimit(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	db := fixtureDB(t, h)
	// A full set of workspace grants plus one organization member can exceed the list limit.
	sqlExec(t, db, `WITH RECURSIVE people(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM people WHERE i<129)
        INSERT INTO users(id,google_sub,email,email_verified)
        SELECT printf('A0000000-0000-4000-8000-%012d',i),printf('person%d',i),printf('person%d@example.invalid',i),1 FROM people`)
	sqlExec(t, db, "INSERT INTO memberships VALUES(?,?,'member')", uid(129), owner.PersonalOrganizationID)
	sqlExec(t, db, `INSERT INTO grants(id,workspace_id,document,user_id,role)
        SELECT id,?,'',id,'viewer' FROM users WHERE google_sub GLOB 'person*' AND id<>?`, ws, uid(129))
	sqlExec(t, db, `INSERT INTO document_views(workspace_id,document,user_id,opened_at)
        SELECT ?,?,id,unixepoch() FROM users WHERE google_sub GLOB 'person*'`, ws, uid(10))
	got := presenceResponse(t, viewRequest(h, testToken, ws, presenceJSON(1, 10, 20, "viewing"), "list")).Viewers
	if len(got) != 128 || got[0].UserID != uid(1) || got[127].UserID != uid(128) {
		t.Fatal("should return the first 128 accounts for tied open times", len(got))
	}
}
