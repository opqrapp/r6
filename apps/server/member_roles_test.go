package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestOrganizationRoleChanges(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	inviteAndJoin(t, h, team.ID)
	root := organizationsPath + "/" + team.ID
	members := root + "/members/"
	promote := `{"expected":"member","role":"admin"}`
	demote := `{"expected":"admin","role":"member"}`
	expect(t, call(h, "PUT", members+owner.UserID, demote), 403)
	expect(t, requestAs(h, otherToken, "PUT", members+owner.UserID, demote), 403)
	expect(t, call(h, "PUT", organizationsPath+"/"+owner.PersonalOrganizationID+"/members/"+b.UserID, promote), 403)
	expect(t, call(h, "PUT", members+b.UserID, demote), 409)
	paths := []string{}
	for i, access := range []string{"", shareRequest(b.Email, "viewer"), fmt.Sprintf(`{"organizationID":%q,"role":"editor"}`, team.ID)} {
		body := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"공간%d","access":[%s]}`, team.ID, uid(420+i), i, access)
		space := defaultResult(t, call(h, "POST", spaces, body))
		path := spaces + "/" + space.ID
		expect(t, call(h, "POST", path+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 200)
		paths = append(paths, path)
	}
	expect(t, call(h, "PUT", members+b.UserID, promote), 200)
	expect(t, call(h, "PUT", members+b.UserID, promote), 409)
	for _, path := range paths {
		if got := defaultResult(t, requestAs(h, otherToken, "GET", path, "")); !got.CanManage || got.Role != "owner" {
			t.Fatal(got)
		}
	}
	invite := invitationResult(t, requestAs(h, otherToken, "POST", root+"/invitations", `{"email":"pending@example.invalid","role":"admin"}`))
	expect(t, call(h, "PUT", members+b.UserID, demote), 200)
	expect(t, requestAs(h, otherToken, "GET", paths[0], ""), 404)
	expect(t, requestAs(h, otherToken, "PUT", members+owner.UserID, demote), 403)
	for i, role := range []string{"viewer", "editor"} {
		if got := defaultResult(t, requestAs(h, otherToken, "GET", paths[i+1], "")); got.CanManage || got.Role != role {
			t.Fatal(got)
		}
	}
	expect(t, call(h, "PUT", members+b.UserID, promote), 200)
	if strings.Contains(expect(t, call(h, "GET", root+"/invitations", ""), 200), invite.ID) {
		t.Fatal("demoted admin's invitation revived")
	}
}
