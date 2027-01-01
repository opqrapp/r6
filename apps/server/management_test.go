package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"r6/server/internal/publications"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func offers(t *testing.T, h *server, token string) []catalog.ManagementOffer {
	t.Helper()
	raw := expect(t, requestAs(h, token, "GET", "/v1/management", ""), 200)
	var list struct {
		Transfers []catalog.ManagementOffer `json:"transfers"`
	}
	if err := json.Unmarshal([]byte(raw), &list); err != nil {
		t.Fatal(err)
	}
	return list.Transfers
}

func TestWorkspaceManagementNeedsBothApprovals(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	receiver := createTeam(t, h)
	owner := login(t, h, "b", otherToken)
	stranger := login(t, h, "c", thirdToken)
	inviteAndJoin(t, h, receiver.ID)
	primary := defaultResult(t, requestAs(h, otherToken, "POST", defaultPath, ""))
	register := fmt.Sprintf(`{"name":"봄 전시","requestID":%q,"organizationID":%q,"access":[%s]}`, uid(525), owner.PersonalOrganizationID, shareRequest(stranger.Email, "viewer"))
	created := defaultResult(t, requestAs(h, otherToken, "POST", spaces, register))
	path := spaces + "/" + created.ID
	expect(t, requestAs(h, otherToken, "POST", path+"/changes", strings.ReplaceAll(seed, ws, created.ID)), 200)
	var preview string
	manage := func(token, space, action, rev string) *httptest.ResponseRecorder {
		input := fmt.Sprintf(`{"action":%q,"organizationID":%q,"revision":%q,"preview":%q}`, action, receiver.ID, rev, preview)
		return requestAs(h, token, "POST", spaces+"/"+space+"/management", input)
	}
	access := func(space string) catalog.WorkspaceAccess {
		return accessResponse(t, requestAs(h, otherToken, "GET", spaces+"/"+space+"/access", ""))
	}
	expect(t, manage(otherToken, primary.ID, "request", access(primary.ID).Revision), 409)
	rev := access(created.ID).Revision
	expect(t, manage(thirdToken, created.ID, "request", rev), 404)
	review := func(rev string) catalog.ManagementReview {
		raw := expect(t, manage(otherToken, created.ID, "review", rev), 200)
		var r catalog.ManagementReview
		if err := json.Unmarshal([]byte(raw), &r); err != nil {
			t.Fatal(err)
		}
		preview = r.Preview
		return r
	}
	expect(t, manage(otherToken, created.ID, "request", rev), 409)
	if r := review(rev); r.Former.None != 1 || r.Incoming.None != 1 || r.SenderAfter != "none" || r.Web != 0 || r.People != 1 {
		t.Fatal(r)
	}
	db, err := existingDB(t.Context(), filepath.Join(h.root, created.ID))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	publish := func(author, version string, expires int64) {
		tx, err := db.BeginTx(t.Context(), nil)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback()
		r := publications.Record{Token: strings.Repeat(version, 64), Version: strings.Repeat(version, 32), Snapshot: []byte("post"), ExpiresAt: expires}
		if err = publications.Save(t.Context(), tx, author, uid(40), r); err != nil {
			t.Fatal(err)
		}
		if err = tx.Commit(); err != nil {
			t.Fatal(err)
		}
	}
	publish(owner.UserID, "a", 0)
	if r := review(rev); r.Private != 1 || r.Web != 1 {
		t.Fatal(r)
	}
	expect(t, manage(otherToken, created.ID, "request", rev), 409)
	publish(owner.UserID, "b", 1)
	publish("", "c", 0)
	if r := review(rev); r.Private != 0 || r.Web != 1 {
		t.Fatal(r)
	}
	publish("", "d", 0)
	expect(t, manage(otherToken, created.ID, "request", rev), 409)
	review(rev)
	expect(t, manage(otherToken, created.ID, "request", rev), 200)
	stale := offers(t, h, testToken)[0]
	publish(owner.UserID, "e", 0)
	expect(t, manage(testToken, created.ID, "accept", stale.Revision), 409)
	if offer := offers(t, h, testToken)[0]; !offer.Stale || offer.Review.Private != 1 {
		t.Fatal(offer)
	}
	expect(t, manage(testToken, created.ID, "decline", stale.Revision), 200)
	publish(owner.UserID, "f", 1)
	review(rev)
	expect(t, manage(otherToken, created.ID, "request", rev), 200)
	stale = offers(t, h, testToken)[0]
	publish("", "1", 0)
	expect(t, manage(testToken, created.ID, "accept", stale.Revision), 409)
	expect(t, manage(testToken, created.ID, "decline", stale.Revision), 200)
	review(rev)
	expect(t, manage(otherToken, created.ID, "request", rev), 200)
	stale = offers(t, h, testToken)[0]
	cat := fixtureDB(t, h)
	for _, role := range []string{"member", "admin"} {
		sqlExec(t, cat, "UPDATE memberships SET role=? WHERE user_id=? AND organization_id=?", role, owner.UserID, owner.PersonalOrganizationID)
	}
	expect(t, manage(testToken, created.ID, "accept", stale.Revision), 404)
	review(rev)
	expect(t, manage(otherToken, created.ID, "request", rev), 200)
	if got := access(created.ID); got.TransferOrganizationID != receiver.ID {
		t.Fatal(got)
	}
	if got := offers(t, h, thirdToken); len(got) != 0 {
		t.Fatal("wrong recipient", got)
	}
	pending := offers(t, h, testToken)
	if len(pending) != 1 || pending[0].WorkspaceName != "봄 전시" || pending[0].Review.People != 1 {
		t.Fatal(pending)
	}
	expect(t, call(h, "GET", path, ""), 404)
	expect(t, manage(otherToken, created.ID, "accept", pending[0].Revision), 404)
	expect(t, manage(otherToken, created.ID, "cancel", access(created.ID).TransferID), 200)
	expect(t, manage(otherToken, created.ID, "request", rev), 200)
	expect(t, manage(otherToken, created.ID, "cancel", pending[0].Revision), 409)
	expect(t, manage(testToken, created.ID, "accept", pending[0].Revision), 404)
	pending = offers(t, h, testToken)
	changed := access(created.ID)
	changed.Access[0].Role = "editor"
	next := accessResponse(t, confirmAccess(t, h, otherToken, path+"/access", approvedAccess(t, changed, changed.Access)))
	expect(t, manage(testToken, created.ID, "accept", pending[0].Revision), 409)
	expect(t, manage(testToken, created.ID, "decline", pending[0].Revision), 200)
	review(next.Revision)
	expect(t, manage(otherToken, created.ID, "request", next.Revision), 200)
	pending = offers(t, h, testToken)
	expect(t, manage(testToken, created.ID, "accept", pending[0].Revision), 200)
	h = serve(t, root)
	if len(offers(t, h, testToken)) != 0 {
		t.Fatal("not cleared")
	}
	got := defaultResult(t, call(h, "GET", path, ""))
	if got.ID != created.ID || got.OrganizationID != receiver.ID || !got.CanManage {
		t.Fatal(got)
	}
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	if share := defaultResult(t, requestAs(h, thirdToken, "GET", path, "")); share.Role != "editor" || share.CanManage {
		t.Fatal(share)
	}
}

func TestOrganizationSpaceRolesAreIndependentOfPersonalGrants(t *testing.T) {
	h := serve(t, t.TempDir())
	team := createTeam(t, h)
	member := login(t, h, "b", otherToken)
	inviteAndJoin(t, h, team.ID)
	path := "/v1/organizations/" + team.ID + "/spaces"
	check := func(token string, hasManaged bool, expected ...catalog.OrganizationSpace) {
		t.Helper()
		var result struct {
			Spaces           []catalog.OrganizationSpace `json:"spaces"`
			HasManagedSpaces *bool                       `json:"hasManagedSpaces"`
		}
		data := expect(t, requestAs(h, token, "GET", path, ""), 200)
		if err := json.Unmarshal([]byte(data), &result); err != nil || len(result.Spaces) != len(expected) {
			t.Fatal(err, data)
		}
		if result.HasManagedSpaces == nil || *result.HasManagedSpaces != hasManaged {
			t.Fatalf("want hasManagedSpaces=%t, got %s", hasManaged, data)
		}
		for i, space := range expected {
			if space != result.Spaces[i] {
				t.Fatal(i, space, data)
			}
		}
	}
	owner := login(t, h, "a", testToken)
	data := fmt.Sprintf(`{"organizationID":%q,"name":"A","requestID":%q,"access":[{"organizationID":%q,"role":"viewer"},%s]}`, owner.PersonalOrganizationID, uid(945), team.ID, shareRequest(member.Email, "editor"))
	space := defaultResult(t, call(h, "POST", spaces, data))
	check(testToken, false)
	publish := func(id string) {
		expect(t, call(h, "POST", spaces+"/"+id+"/changes", strings.ReplaceAll(seed, ws, id)), 200)
	}
	publish(space.ID)
	check(otherToken, false)
	sharing := catalog.OrganizationSpace{ID: space.ID, Name: "A", Role: "viewer"}
	check(testToken, false, sharing)
	data = fmt.Sprintf(`{"organizationID":%q,"name":"B","requestID":%q,"access":[]}`, team.ID, uid(946))
	managed := defaultResult(t, call(h, "POST", spaces, data))
	check(testToken, true, sharing)
	check(otherToken, false)
	publish(managed.ID)
	check(testToken, true, sharing, catalog.OrganizationSpace{ID: managed.ID, Name: "B", Managed: true})
	expect(t, call(h, "PATCH", spaces+"/"+managed.ID, `{"revision":0,"deleted":true}`), 200)
	check(testToken, false, sharing)
}
