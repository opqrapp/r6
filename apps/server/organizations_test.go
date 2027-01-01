package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

const organizationsPath = "/v1/organizations"

func createTeam(t *testing.T, h *server) catalog.Organization {
	t.Helper()
	body := expect(t, call(h, "POST", organizationsPath, `{"name":"  편집팀  "}`), 200)
	var team catalog.Organization
	if err := json.Unmarshal([]byte(body), &team, json.RejectUnknownMembers(true)); err != nil ||
		!uuid.MatchString(team.ID) || team.Name != "편집팀" || team.Role != "admin" {
		t.Fatal("bad organization", body, err)
	}
	return team
}

func organizationPeople(t *testing.T, w *httptest.ResponseRecorder) []catalog.OrganizationMember {
	t.Helper()
	raw := expect(t, w, 200)
	var roster organizationRoster
	if err := json.Unmarshal([]byte(raw), &roster, json.RejectUnknownMembers(true)); err != nil || len(roster.Members) == 0 {
		t.Fatal("bad organization roster", raw, err)
	}
	return roster.Members
}

func organizationRole(t *testing.T, h *server, token, org string, sharing, roles bool) string {
	t.Helper()
	path := "/v1/me"
	if sharing {
		path += "?sharing=1"
	}
	r := httptest.NewRequest("GET", path, nil)
	r.Header.Set("Authorization", "Bearer "+token)
	if roles {
		r.Header.Set("X-R6-Organization-Roles", "1")
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	var profile catalog.Profile
	if err := json.Unmarshal([]byte(expect(t, w, 200)), &profile); err != nil {
		t.Fatal(err)
	}
	for _, o := range profile.Organizations {
		if o.ID == org {
			return o.Role
		}
	}
	return ""
}

func TestOrganizationMembershipLifecycle(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID
	members := path + "/members"
	const invite = `{"email":" B@EXAMPLE.invalid "}`
	admin := catalog.OrganizationMember{UserID: a.UserID, Email: a.Email, Role: "admin"}
	if got := organizationPeople(t, call(h, "GET", members, "")); len(got) != 1 || got[0] != admin {
		t.Fatal(got)
	}
	for _, try := range []struct{ method, path, body string }{
		{"GET", members, ""}, {"POST", path + "/invitations", invite}, {"DELETE", members + "/" + a.UserID, ""}, {"DELETE", path, ""},
	} {
		raw := expect(t, requestAs(h, otherToken, try.method, try.path, try.body), 404)
		if strings.Contains(raw, team.Name) || strings.Contains(raw, a.Email) {
			t.Fatal("unrelated user saw organization details")
		}
	}
	want := []catalog.OrganizationMember{admin, {UserID: b.UserID, Email: b.Email, Role: "member"}}
	inviteAndJoin(t, h, team.ID)
	if got := organizationPeople(t, call(h, "GET", members, "")); !slices.Equal(got, want) {
		t.Fatal(got)
	}
	h = serve(t, root)
	if got := organizationPeople(t, requestAs(h, otherToken, "GET", members, "")); !slices.Equal(got, want) {
		t.Fatal("membership was not persistent", got)
	}
	if organizationRole(t, h, testToken, team.ID, true, true) != "admin" ||
		organizationRole(t, h, otherToken, team.ID, true, true) != "member" ||
		organizationRole(t, h, otherToken, team.ID, true, false) != "guest" ||
		organizationRole(t, h, otherToken, team.ID, false, false) != "" ||
		organizationRole(t, h, thirdToken, team.ID, true, true) != "" {
		t.Fatal("new or legacy profile returned the wrong role")
	}
	expect(t, call(h, "POST", path+"/invitations", invite), 409)
	expect(t, call(h, "DELETE", members+"/"+a.UserID, ""), 403)
	expect(t, call(h, "DELETE", members+"/"+c.UserID, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", organizationsPath+"/"+team.ID+"/invitations", `{"email":"c@example.invalid"}`), 403)
	expect(t, requestAs(h, otherToken, "DELETE", path, ""), 403)
	expect(t, requestAs(h, otherToken, "DELETE", members+"/"+a.UserID, ""), 403)
	expect(t, requestAs(h, otherToken, "DELETE", members+"/"+b.UserID, ""), 204)
	expect(t, requestAs(h, otherToken, "GET", members, ""), 404)
	inviteAndJoin(t, h, team.ID)
	if got := organizationPeople(t, call(h, "DELETE", members+"/"+b.UserID, "")); len(got) != 1 || got[0] != admin {
		t.Fatal("wrong roster after removal", got)
	}
	inviteAndJoin(t, h, team.ID)
	expect(t, call(h, "DELETE", path, ""), 204)
	for _, token := range []string{testToken, otherToken} {
		if organizationRole(t, h, token, team.ID, true, true) != "" {
			t.Fatal("membership survived deletion")
		}
		expect(t, requestAs(h, token, "GET", members, ""), 404)
	}
	if next := createTeam(t, h); next.ID == team.ID {
		t.Fatal("deleted organization ID was reused")
	}
}

func TestOrganizationInputAndPersonalProtection(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	personal := organizationsPath + "/" + a.PersonalOrganizationID
	const invite = `{"email":"b@example.invalid"}`
	expect(t, requestAs(h, "", "POST", organizationsPath, `{"name":"팀"}`), 401)
	expect(t, call(h, "GET", personal+"/members", ""), 200)
	expect(t, call(h, "POST", personal+"/invitations", invite), 403)
	expect(t, call(h, "DELETE", personal+"/members/"+a.UserID, ""), 403)
	expect(t, call(h, "DELETE", personal, ""), 403)
	expect(t, call(h, "POST", organizationsPath, `{"name":"개인"}`), 409)
	for _, name := range []string{"", " ", ".hidden", "a:b", "a/b", "a\\b", "a\nb", "a\u200bb", strings.Repeat("한", 61)} {
		expect(t, call(h, "POST", organizationsPath, fmt.Sprintf(`{"name":%q}`, name)), 400)
	}
	expect(t, call(h, "POST", organizationsPath, `{"name":"팀","role":"admin"}`), 400)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID
	members := path + "/members"
	expect(t, call(h, "POST", organizationsPath, `{"name":"편집팀"}`), 409)
	expect(t, call(h, "GET", members+"?other=1", ""), 400)
	expect(t, call(h, "POST", organizationsPath+"/invalid/invitations", invite), 400)
	expect(t, call(h, "DELETE", members+"/invalid", ""), 400)
	expect(t, call(h, "DELETE", path, "{}"), 400)
	for _, body := range []string{"{}", `{"email":"a b@x"}`, `{"email":"b@@x"}`, `{"email":"no-address"}`,
		`{"role":"owner","email":"b@example.invalid"}`, `{"userID":"member","email":"b@example.invalid"}`} {
		expect(t, call(h, "POST", path+"/invitations", body), 400)
	}
	expect(t, call(h, "POST", path+"/invitations", `{"email":"nobody@example.invalid"}`), 200)
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE users SET email_verified=0 WHERE id=?", b.UserID)
	expect(t, call(h, "POST", path+"/invitations", invite), 200)
	if len(incoming(t, h, otherToken)) != 0 {
		t.Fatal("unverified account received invitation")
	}
	sqlExec(t, db, "UPDATE users SET email=?,email_verified=1", b.Email)
	expect(t, call(h, "POST", path+"/invitations", invite), 409)
	sqlExec(t, db, "INSERT INTO memberships VALUES(?,?,'admin')", b.UserID, team.ID)
	expect(t, call(h, "DELETE", members+"/"+b.UserID, ""), 403)
	expect(t, requestAs(h, otherToken, "DELETE", members+"/"+a.UserID, ""), 403)
	if len(organizationPeople(t, call(h, "GET", members, ""))) != 2 {
		t.Fatal("an administrator could remove a peer")
	}
}

func TestOrganizationRename(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	login(t, h, "b", otherToken)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID
	const rename = `{"expected":"편집팀","name":"  Cafe\u0301  "}`
	expect(t, call(h, "PATCH", organizationsPath+"/"+a.PersonalOrganizationID, rename), 403)
	expect(t, requestAs(h, otherToken, "PATCH", path, rename), 404)
	inviteAndJoin(t, h, team.ID)
	expect(t, requestAs(h, otherToken, "PATCH", path, rename), 403)
	expect(t, call(h, "PATCH", path+"?other=1", rename), 400)
	for _, body := range []string{
		`{"name":"팀"}`, `{"expected":"편집팀"}`, `{"expected":"편집팀","name":"a:b"}`,
		`{"expected":"편집팀","name":"팀","role":"admin"}`, `{"expected":"","name":"팀"}`,
	} {
		expect(t, call(h, "PATCH", path, body), 400)
	}
	expect(t, call(h, "POST", organizationsPath, `{"name":"ABC"}`), 200)
	expect(t, call(h, "PATCH", path, `{"expected":"편집팀","name":"abc"}`), 409)
	team.Name = "Café"
	for range 2 {
		raw := expect(t, call(h, "PATCH", path, rename), 200)
		var got catalog.Organization
		if err := json.Unmarshal([]byte(raw), &got, json.RejectUnknownMembers(true)); err != nil || got != team {
			t.Fatal("unexpected rename response", raw, err)
		}
	}
	expect(t, call(h, "PATCH", path, `{"expected":"편집팀","name":"덮어쓰기"}`), 409)
	expect(t, call(h, "PATCH", path, `{"expected":"Café","name":"CAFé"}`), 200)
	profile, err := h.catalog.Profile(t.Context(), a.UserID)
	team.Name = "CAFé"
	if err != nil || !slices.Contains(profile.Organizations, team) {
		t.Fatal("renamed organization missing", profile, err)
	}
}

func TestOrganizationRenameRechecksAdministrator(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID
	inviteAndJoin(t, h, team.ID)
	member := path + "/members/" + b.UserID
	expect(t, call(h, "PUT", member, `{"expected":"member","role":"admin"}`), 200)
	const rename = `{"expected":"편집팀","name":"출판팀"}`
	finish := pendingUpload(t, h, otherToken, "PATCH", path, rename)
	expect(t, call(h, "PUT", member, `{"expected":"admin","role":"member"}`), 200)
	finish(403)
	expect(t, call(h, "PATCH", path, rename), 200)
	expect(t, requestAs(h, otherToken, "PATCH", path, rename), 403)
}
