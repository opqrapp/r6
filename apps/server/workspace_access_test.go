package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func accessResponse(t *testing.T, response *httptest.ResponseRecorder) catalog.WorkspaceAccess {
	t.Helper()
	raw := expect(t, response, 200)
	var result catalog.WorkspaceAccess
	if err := json.Unmarshal([]byte(raw), &result, json.RejectUnknownMembers(true)); err != nil || !hash.MatchString(result.Revision) || result.Access == nil {
		t.Fatal(err, raw)
	}
	return result
}

func confirmAccess(t *testing.T, h *server, token, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	proposed := requestAs(h, token, "POST", path, body)
	if proposed.Code != 200 {
		return proposed
	}
	review := accessResponse(t, proposed)
	var input catalog.WorkspaceAccess
	if err := json.Unmarshal([]byte(body), &input); err != nil {
		t.Fatal(err)
	}
	return requestAs(h, token, "PUT", path, approvedAccess(t, review, input.Access))
}

func accessBody(revision, entries string) string {
	return fmt.Sprintf(`{"revision":%q,"access":[%s]}`, revision, entries)
}

func TestAccessRegistrationRetriesAndLegacyCompatibility(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	inviteAndJoin(t, h, team.ID)
	create := func(request int, access string) *httptest.ResponseRecorder {
		return call(h, "POST", spaces, fmt.Sprintf(`{"name":"설계","requestID":%q,"organizationID":%q%s}`, uid(request), team.ID, access))
	}
	for _, access := range []string{"null", `[{}]`, `[{"email":"b@example.invalid","role":"owner"}]`, `[{"email":"b@example.invalid","organizationID":"` + team.ID + `","role":"viewer"}]`} {
		expect(t, create(301, `,"access":`+access), 400)
	}
	if raw := expect(t, create(301, `,"access":[{"email":"missing@example.invalid","role":"viewer"}]`), 404); raw != `{"error":"registration-rejected"}` {
		t.Fatal(raw)
	}
	empty := `,"access":[]`
	personal := defaultResult(t, create(301, empty))
	if !personal.ExplicitAccess {
		t.Fatal("missing explicit marker")
	}
	if defaultResult(t, create(301, empty)).ID != personal.ID {
		t.Fatal("retry created a duplicate")
	}
	if raw := expect(t, create(301, ""), 409); strings.Contains(raw, "registration-rejected") {
		t.Fatal("unsafe discard on replay", raw)
	}
	expect(t, create(301, `,"access":[`+shareRequest(b.Email, "viewer")+`]`), 409)
	path := spaces + "/" + personal.ID
	expect(t, call(h, "POST", path+"/changes", strings.ReplaceAll(seed, ws, personal.ID)), 200)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	if got := accessResponse(t, call(h, "GET", path+"/access", "")); len(got.Access) != 0 {
		t.Fatal(got)
	}
	legacy := defaultResult(t, create(302, ""))
	if legacy.ExplicitAccess {
		t.Fatal("legacy client acquired explicit marker")
	}
	old := spaces + "/" + legacy.ID
	expect(t, call(h, "POST", old+"/changes", strings.ReplaceAll(seed, ws, legacy.ID)), 200)
	if member := defaultResult(t, requestAs(h, otherToken, "GET", old, "")); member.Role != "editor" || !member.Inherited {
		t.Fatal(member)
	}
	state := accessResponse(t, call(h, "GET", old+"/access", ""))
	if len(state.Access) != 1 || state.Access[0].OrganizationID != team.ID || state.Access[0].Role != "editor" {
		t.Fatal(state)
	}
	accessResponse(t, confirmAccess(t, h, testToken, old+"/access", accessBody(state.Revision, shareRequest(b.Email, "viewer"))))
	if member := defaultResult(t, requestAs(h, otherToken, "GET", old, "")); member.Role != "viewer" || member.Inherited {
		t.Fatal(member)
	}
	expect(t, requestAs(h, otherToken, "POST", old+"/changes", op(1, folder(3))), 403)
}

func TestTeamAccessAndDirectShares(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	owner := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	a := createTeam(t, h)
	team, err := h.catalog.CreateOrganization(t.Context(), owner.UserID, "제품")
	if err != nil {
		t.Fatal(err)
	}
	inviteAndJoin(t, h, a.ID)
	inviteAndJoin(t, h, team.ID)
	first := fmt.Sprintf(`{"organizationID":%q,"email":"","role":"editor"}`, a.ID)
	second := fmt.Sprintf(`{"organizationID":%q,"name":"","role":"viewer"}`, team.ID)
	create := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"협업","access":[%s,%s,%s]}`, owner.PersonalOrganizationID, uid(303), first, second, shareRequest(c.Email, "viewer"))
	space := defaultResult(t, call(h, "POST", spaces, create))
	path := spaces + "/" + space.ID
	expect(t, call(h, "POST", path+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 200)
	h = serve(t, root)
	if got := guestWorkspace(t, h, otherToken); got.ID != space.ID || got.Role != "editor" || got.Inherited || got.CanManage {
		t.Fatal(got)
	}
	if role := organizationRole(t, h, otherToken, owner.PersonalOrganizationID, true, true); role != "guest" {
		t.Fatal(role)
	}
	expect(t, requestAs(h, otherToken, "GET", path+"/access", ""), 404)
	checkSelf := func(token string, want catalog.Collaborator) {
		t.Helper()
		got := sharingRoster(t, requestAs(h, token, "GET", path+"/collaborators", ""))
		if len(got) != 1 || got[0] != want {
			t.Fatalf("expected only the caller's effective workspace permission, got %+v", got)
		}
	}
	checkSelf(otherToken, catalog.Collaborator{UserID: b.UserID, Email: b.Email, Role: "editor", Inherited: true})
	checkSelf(thirdToken, catalog.Collaborator{UserID: c.UserID, Email: c.Email, Role: "viewer"})
	if got := sharingRoster(t, call(h, "GET", path+"/collaborators", "")); len(got) != 3 {
		t.Fatal("manager lost access to the workspace roster", got)
	}
	if got := sharingRoster(t, requestAs(h, thirdToken, "GET", path+"/members", "")); len(got) != 2 {
		t.Fatal("mention candidates changed with the sharing roster", got)
	}
	for _, endpoint := range []string{"/collaborators", "/members"} {
		raw := expect(t, requestAs(h, thirdToken, "GET", path+endpoint, ""), 200)
		if strings.Contains(raw, b.Email) || strings.Contains(raw, b.UserID) {
			t.Fatal("external team roster exposed", raw)
		}
	}
	initial := accessResponse(t, call(h, "GET", path+"/access", ""))
	if len(initial.Access) != 3 || initial.Access[0].OrganizationID == "" || initial.Access[2].Email != c.Email {
		t.Fatal(initial)
	}
	change := func(rev, target string) *httptest.ResponseRecorder {
		return confirmAccess(t, h, testToken, path+"/access", accessBody(rev, target))
	}
	expect(t, change(initial.Revision, shareRequest("missing@example.invalid", "editor")), 404)
	expect(t, change(initial.Revision, second+","+second), 409)
	if got := guestWorkspace(t, h, otherToken); got.Role != "editor" {
		t.Fatal("failed update modified access", got)
	}
	next := accessResponse(t, change(initial.Revision, second))
	if got := guestWorkspace(t, h, otherToken); got.Role != "viewer" {
		t.Fatal("role inherited from removed team", got)
	}
	expect(t, requestAs(h, thirdToken, "GET", path, ""), 404)
	expect(t, change(initial.Revision, first), 409)
	next = accessResponse(t, change(next.Revision, second+","+shareRequest(b.Email, "editor")))
	checkSelf(otherToken, catalog.Collaborator{UserID: b.UserID, Email: b.Email, Role: "editor"})
	expect(t, call(h, "DELETE", organizationsPath+"/"+team.ID+"/members/"+b.UserID, ""), 200)
	if got := guestWorkspace(t, h, otherToken); got.Role != "editor" {
		t.Fatal("direct grant removed on departure", got)
	}
	expect(t, change(next.Revision, ""), 409)
	latest := accessResponse(t, call(h, "GET", path+"/access", ""))
	accessResponse(t, change(latest.Revision, ""))
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
}

func TestManagedAccountBlockAndRejoin(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	manager := createTeam(t, h)
	otherTeam, err := h.catalog.CreateOrganization(t.Context(), a.UserID, "겸직")
	if err != nil {
		t.Fatal(err)
	}
	inviteAndJoin(t, h, otherTeam.ID)
	create := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"검토","access":[{"organizationID":%q,"role":"viewer"},%s]}`, manager.ID, uid(305), otherTeam.ID, shareRequest(b.Email, "editor"))
	space := defaultResult(t, call(h, "POST", spaces, create))
	path := spaces + "/" + space.ID
	expect(t, call(h, "POST", path+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 200)
	join := func() {
		invitation := invitationResult(t, call(h, "POST", organizationsPath+"/"+manager.ID+"/invitations", inviteB))
		expect(t, requestAs(h, otherToken, "POST", receivedInvitations+"/"+invitation.ID+"/accept", `{"replaceShares":false}`), 204)
	}
	join()
	remove := organizationsPath + "/" + manager.ID + "/members/" + b.UserID
	ordinary := reviewMember(t, h, remove, false)
	if len(ordinary.Spaces) != 1 || ordinary.Spaces[0].After != "editor" || ordinary.Spaces[0].Direct != "editor" {
		t.Fatal(ordinary)
	}
	commitMember(t, h, remove, ordinary, false, 200)
	if got := guestWorkspace(t, h, otherToken); got.Role != "editor" {
		t.Fatal("ordinary departure deleted direct grant", got)
	}
	join()
	expect(t, requestAs(h, otherToken, "DELETE", remove+"?block=1", ""), 403)
	expect(t, call(h, "DELETE", remove+"?block=1", ""), 403)
	commitMember(t, h, remove, reviewMember(t, h, remove, true), true, 200)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	expect(t, call(h, "PUT", path+"/collaborators", shareRequest(b.Email, "editor")), 409)
	join()
	if got := guestWorkspace(t, h, otherToken); got.Role != "viewer" {
		t.Fatal("rejoin resurrected revoked direct grant", got)
	}
}

func TestDocumentGrantSurvivesLinkedWorkspace(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	inviteAndJoin(t, h, team.ID)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")), document(11, 0, rankedLine(21, "8")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	alias := guestWorkspace(t, h, otherToken)
	path := prefix + "/access"
	before := accessResponse(t, call(h, "GET", path, ""))
	viewer := fmt.Sprintf(`{"organizationID":%q,"role":"viewer"}`, team.ID)
	linked := accessResponse(t, confirmAccess(t, h, testToken, path, accessBody(before.Revision, viewer)))
	if got := defaultResult(t, requestAs(h, otherToken, "GET", prefix, "")); got.Role != "viewer" {
		t.Fatal("document exception expanded", got)
	}
	if got := defaultResult(t, requestAs(h, otherToken, "GET", spaces+"/"+alias.ID, "")); got.Role != "editor" || got.DocumentID != uid(10) {
		t.Fatal(got)
	}
	expect(t, requestAs(h, otherToken, "POST", changes, op(2, folder(4))), 403)
	accessResponse(t, confirmAccess(t, h, testToken, path, accessBody(linked.Revision, "")))
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	if got := guestWorkspace(t, h, otherToken); got.ID != alias.ID || got.Name != alias.Name {
		t.Fatal(got)
	}
	if raw := expect(t, requestAs(h, otherToken, "GET", spaces+"/"+alias.ID+"/changes", ""), 200); strings.Contains(raw, uid(11)) {
		t.Fatal("unshared document leaked", raw)
	}
}

func TestExplicitMemberDocumentProjectionAndOrganizationDeletion(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	manager := createTeam(t, h)
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", manager.ID, ws)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	path := prefix + "/access"
	old := accessResponse(t, call(h, "GET", path, ""))
	accessResponse(t, confirmAccess(t, h, testToken, path, accessBody(old.Revision, "")))
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	alias := guestWorkspace(t, h, otherToken)
	if !alias.ExplicitAccess || alias.DocumentID != uid(10) || alias.ID == ws {
		t.Fatal(alias)
	}
	inviteAndJoin(t, h, manager.ID)
	if got := guestWorkspace(t, h, otherToken); got != alias {
		t.Fatal("membership replaced explicit projection", got)
	}
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	team, err := h.catalog.CreateOrganization(t.Context(), a.UserID, "독립 팀")
	if err != nil {
		t.Fatal(err)
	}
	inviteAndJoin(t, h, team.ID)
	before := accessResponse(t, call(h, "GET", path, ""))
	editor := fmt.Sprintf(`{"organizationID":%q,"role":"editor"}`, team.ID)
	accessResponse(t, confirmAccess(t, h, testToken, path, accessBody(before.Revision, editor)))
	if got := guestWorkspace(t, h, otherToken); got.ID != ws || got.Role != "editor" || !got.ExplicitAccess {
		t.Fatal(got)
	}
	expect(t, requestAs(h, otherToken, "GET", spaces+"/"+alias.ID, ""), 404)
	expect(t, call(h, "DELETE", organizationsPath+"/"+team.ID, ""), 204)
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	if got := guestWorkspace(t, h, otherToken); got != alias {
		t.Fatal("lost the original document stream", got)
	}
}

func TestPublishedAccessRecovery(t *testing.T) {
	for _, lookup := range []string{"list", "details"} {
		t.Run(lookup, func(t *testing.T) {
			h := serve(t, t.TempDir())
			guest := login(t, h, "b", otherToken)
			team := createTeam(t, h)
			create := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"협업","access":[%s]}`,
				team.ID, uid(306), shareRequest(guest.Email, "viewer"))
			space := defaultResult(t, call(h, "POST", spaces, create))
			path := spaces + "/" + space.ID
			expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
			if raw := expect(t, requestAs(h, otherToken, "GET", spaces, ""), 200); raw != `{"workspaces":[]}` {
				t.Fatal("unpublished workspace visible", raw)
			}
			if role := organizationRole(t, h, otherToken, team.ID, true, true); role != "" {
				t.Fatal("unpublished organization visible", role)
			}

			db := fixtureDB(t, h)
			sqlExec(t, db, `CREATE TRIGGER fail_confirmation BEFORE DELETE ON pending_access
				BEGIN SELECT RAISE(ABORT,'confirmation failed'); END`)
			expect(t, call(h, "POST", path+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 500)
			sqlExec(t, db, "DROP TRIGGER fail_confirmation")
			if raw := expect(t, call(h, "GET", path+"/changes", ""), 200); !strings.Contains(raw, `"seq":1`) {
				t.Fatal("missing first event", raw)
			}
			if role := organizationRole(t, h, otherToken, team.ID, true, true); role != "" {
				t.Fatal("expected pending access", role)
			}

			for range 2 {
				var got catalog.Workspace
				if lookup == "list" {
					got = guestWorkspace(t, h, otherToken)
				} else {
					got = defaultResult(t, requestAs(h, otherToken, "GET", path, ""))
				}
				if got.ID != space.ID || !got.Published || got.Role != "viewer" || got.CanManage {
					t.Fatal(got)
				}
				if role := organizationRole(t, h, otherToken, team.ID, true, true); role != "guest" {
					t.Fatal("missing guest organization", role)
				}
			}
		})
	}
}
