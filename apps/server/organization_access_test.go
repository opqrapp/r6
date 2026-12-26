package main

import (
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

func TestOrganizationMembershipReplacesDirectShares(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	team := createTeam(t, h)
	members := organizationsPath + "/" + team.ID + "/members"
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=?", team.ID)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	for _, email := range []string{b.Email, c.Email} {
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(email, "viewer")), 200)
	}
	view := guestWorkspace(t, h, otherToken)
	unrelated := guestWorkspace(t, h, thirdToken)
	if view.Inherited || organizationRole(t, h, otherToken, team.ID, true, true) != "guest" {
		t.Fatal("document sharing created a membership")
	}
	expect(t, requestAs(h, otherToken, "GET", members, ""), 404)
	expect(t, requestAs(h, otherToken, "PUT", members, `{"email":"b@example.invalid"}`), 404)
	expect(t, requestAs(h, otherToken, "DELETE", members+"/"+b.UserID, ""), 404)
	// A direct workspace grant hidden in the trash must also be replaced.
	second := spaces + "/" + other
	expect(t, call(h, "POST", second+"/changes", strings.ReplaceAll(seed, ws, other)), 200)
	expect(t, call(h, "PUT", second+"/collaborators", shareRequest(b.Email, "viewer")), 200)
	expect(t, call(h, "PATCH", second, `{"revision":0,"deleted":true}`), 200)
	expect(t, call(h, "PUT", members, `{"email":"b@example.invalid"}`), 200)
	expect(t, requestAs(h, otherToken, "GET", spaces+"/"+view.ID+"/changes", ""), 404)
	if got := guestWorkspace(t, h, otherToken); got.ID != ws || got.Role != "editor" ||
		!got.Inherited || got.CanManage || got.DocumentID != "" || got.CanMigrateLocalV2 {
		t.Fatal("unexpected membership access", got)
	}
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var retained string
	if err := db.QueryRow("SELECT group_concat(id) FROM projections").Scan(&retained); err != nil || retained != unrelated.ID {
		t.Fatal("wrong projections after joining", retained, err)
	}
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "viewer")), 409)
	expect(t, call(h, "DELETE", collaboratorsPath+"/"+b.UserID, ""), 409)
	expect(t, requestAs(h, otherToken, "DELETE", collaboratorsPath+"/"+b.UserID, ""), 403)
	expect(t, requestAs(h, otherToken, "DELETE", members+"/"+b.UserID, ""), 204)
	expect(t, call(h, "PATCH", second, `{"revision":1,"deleted":false}`), 200)
	if raw := expect(t, requestAs(h, otherToken, "GET", spaces, ""), 200); raw != `{"workspaces":[]}` {
		t.Fatal("a previous grant revived after leaving", raw)
	}
	if guestWorkspace(t, h, thirdToken).ID != unrelated.ID {
		t.Fatal("removed another account's grant")
	}
}

func TestOrganizationAccessAndRevocation(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	separate := spaces + "/" + other
	expect(t, call(h, "POST", separate+"/changes", strings.ReplaceAll(seed, ws, other)), 200)
	expect(t, call(h, "PUT", separate+"/collaborators", shareRequest(b.Email, "viewer")), 200)
	team := createTeam(t, h)
	members := organizationsPath + "/" + team.ID + "/members"
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
	expect(t, call(h, "PUT", members, `{"email":"b@example.invalid"}`), 200)
	create := fmt.Sprintf(`{"organizationID":%q,"name":"새 공간","requestID":%q}`, team.ID, uid(99))
	expect(t, requestAs(h, otherToken, "POST", spaces, create), 404)
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404) // Not published.
	initial := op(1, document(10, 0, line(20, 0, "👩‍💻문장")+","+line(21, 1, "예시입니다.")))
	expect(t, call(h, "POST", changes, initial), 200)
	detail := defaultResult(t, requestAs(h, otherToken, "GET", prefix, ""))
	if !detail.Inherited || detail.Role != "editor" || detail.CanManage {
		t.Fatal(detail)
	}
	expect(t, requestAs(h, otherToken, "PATCH", prefix, `{"revision":0,"deleted":true}`), 404)
	expect(t, requestAs(h, otherToken, "PUT", collaboratorsPath, shareRequest("c@example.invalid", "viewer")), 403)
	for _, path := range []string{membersPath, collaboratorsPath, documentCollaborators(10)} {
		list := sharingRoster(t, call(h, "GET", path, ""))
		member := catalog.Collaborator{UserID: b.UserID, Email: b.Email, Role: "editor", Inherited: true}
		if len(list) != 2 || list[1] != member {
			t.Fatal("missing inherited member", list)
		}
	}
	expect(t, requestAs(h, otherToken, "POST", commentsPath, question(a.UserID)), 200)
	expect(t, requestAs(h, otherToken, "POST", changes, op(2, folder(2))), 200)
	p := presenceResponse(t, requestAs(h, otherToken, "POST", prefix+"/presence", presenceJSON(1, 10, 20, "editing")))
	if !p.Inherited || p.Role != "editor" {
		t.Fatal(p)
	}
	finish := pendingUpload(t, h, otherToken, "POST", changes, op(3, folder(3)))
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() { result <- requestAs(h, otherToken, "GET", changes+"?after=2&wait=20", "") }()
	waitForSubscriber(t, h, filepath.Join(h.root, ws))
	expect(t, call(h, "DELETE", members+"/"+b.UserID, ""), 200)
	select {
	case reply := <-result:
		expect(t, reply, 404)
	case <-time.After(3 * time.Second):
		t.Fatal("removing a member did not wake pending polls")
	}
	finish(404)
	if len(events(t, h, 0).Events) != 2 {
		t.Fatal("a removed member published an edit")
	}
	p = presenceResponse(t, call(h, "POST", prefix+"/presence", presenceJSON(2, 10, 20, "viewing")))
	if len(p.Participants) != 0 {
		t.Fatal("revoked presence remained visible")
	}
	for _, path := range []string{changes, commentsPath, prefix, members, membersPath, prefix + "/entries", spaces + "?organization=" + team.ID} {
		expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	}
	if got := guestWorkspace(t, h, otherToken); got.ID != other || got.Role != "viewer" || got.Inherited {
		t.Fatal("membership changed a grant in another organization", got)
	}
}

func TestOrganizationChangeRechecksSession(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	team := createTeam(t, h)
	members := organizationsPath + "/" + team.ID + "/members"
	finish := pendingUpload(t, h, testToken, "PUT", members, `{"email":"b@example.invalid"}`)
	expect(t, call(h, "DELETE", "/v1/session", ""), 204)
	finish(401)
	expect(t, requestAs(h, otherToken, "GET", members, ""), 404)
}

func TestDeleteOrganizationProtectsActiveSpacesAndPreservesTrash(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID
	expect(t, call(h, "PUT", path+"/members", `{"email":"b@example.invalid"}`), 200)
	create := fmt.Sprintf(`{"organizationID":%q,"name":"조직 자료","requestID":%q}`, team.ID, uid(42))
	space := defaultResult(t, call(h, "POST", spaces, create))
	base := spaces + "/" + space.ID
	expect(t, call(h, "DELETE", path, ""), 409)
	expect(t, call(h, "POST", base+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 200)
	expect(t, call(h, "PUT", base+"/collaborators", shareRequest("c@example.invalid", "viewer")), 200)
	expect(t, call(h, "DELETE", path, ""), 409)
	expect(t, call(h, "PATCH", base, `{"revision":0,"deleted":true}`), 200)
	expect(t, call(h, "DELETE", path, ""), 204)
	for _, token := range []string{testToken, otherToken, thirdToken} {
		if organizationRole(t, h, token, team.ID, true, true) != "" {
			t.Fatal("organization still visible")
		}
		expect(t, requestAs(h, token, "GET", spaces+"?organization="+team.ID+"&trash=1", ""), 404)
		expect(t, requestAs(h, token, "PATCH", base, `{"revision":1,"deleted":false}`), 404)
	}
	expect(t, call(h, "POST", spaces, create), 404)
	db := fixtureDB(t, h)
	var deleted, grants int
	err := db.QueryRow(`SELECT deleted,(SELECT count(*) FROM grants WHERE workspace_id=?1)
                  FROM workspace_metadata WHERE workspace_id=?1`, space.ID).Scan(&deleted, &grants)
	if err != nil || deleted != 1 || grants != 0 {
		t.Fatal("archived space or grants inconsistent", deleted, grants, err)
	}
	if ok, err := published(t.Context(), filepath.Join(h.root, space.ID)); err != nil || !ok {
		t.Fatal("trash lost its history", err)
	}
}
