package main

import (
	"encoding/json/v2"
	"fmt"
	"slices"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func approvedAccess(t *testing.T, preview catalog.WorkspaceAccess, targets []catalog.AccessEntry) string {
	t.Helper()
	body, err := json.Marshal(catalog.WorkspaceAccess{Revision: preview.Revision, Access: targets, Preview: preview.Preview})
	if err != nil {
		t.Fatal(err)
	}
	return string(body)
}

func TestAccessPreviewBindsNewTeamAndDirectGrant(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	team := createTeam(t, h)
	expect(t, call(h, "POST", changes, seed), 200)
	path := prefix + "/access"
	current := accessResponse(t, call(h, "GET", path, ""))
	targets := []catalog.AccessEntry{{OrganizationID: team.ID, Role: "viewer"}}
	preview := func() catalog.WorkspaceAccess {
		result := accessResponse(t, call(h, "POST", path, approvedAccess(t, current, targets)))
		if !hash.MatchString(result.Preview) || result.Revision != current.Revision || !slices.Equal(result.Access, current.Access) {
			t.Fatal(result)
		}
		return result
	}
	for _, invalid := range []string{`""`, `null`, `"invalid"`} {
		body := fmt.Sprintf(`{"revision":%q,"access":[],"preview":%s}`, current.Revision, invalid)
		expect(t, call(h, "PUT", path, body), 400)
	}
	expect(t, call(h, "PUT", path, approvedAccess(t, current, targets)), 400)
	empty := preview()
	if empty.Effects == nil || len(empty.Effects) != 0 {
		t.Fatal("owner was included or empty list omitted", empty)
	}
	inviteAndJoin(t, h, team.ID)
	expect(t, call(h, "PUT", path, approvedAccess(t, empty, targets)), 409)
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	targets = append(targets, catalog.AccessEntry{Email: c.Email, Role: "editor"})
	review := preview()
	want := []catalog.AccessEffect{{Email: b.Email, After: "viewer"}, {Email: c.Email, After: "editor"}}
	if !slices.Equal(review.Effects, want) || preview().Preview != review.Preview {
		t.Fatal("unstable preview", review)
	}
	expect(t, requestAs(h, thirdToken, "GET", prefix, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", path, approvedAccess(t, current, targets)), 404)
	expect(t, call(h, "PUT", path, approvedAccess(t, review, targets[:1])), 409)
	after := accessResponse(t, call(h, "PUT", path, approvedAccess(t, review, targets)))
	if after.Revision == current.Revision || guestWorkspace(t, h, otherToken).Role != "viewer" || guestWorkspace(t, h, thirdToken).Role != "editor" {
		t.Fatal(after)
	}
	expect(t, call(h, "PUT", path, approvedAccess(t, review, targets)), 409)
}

func TestAccessPreviewShowsOnlyAffectedRoutes(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	first := createTeam(t, h)
	second, err := h.catalog.CreateOrganization(t.Context(), a.UserID, "다른 팀")
	if err != nil {
		t.Fatal(err)
	}
	inviteAndJoin(t, h, first.ID)
	inviteAndJoin(t, h, second.ID)
	expect(t, call(h, "POST", changes, seed), 200)
	path := prefix + "/access"
	state := accessResponse(t, call(h, "GET", path, ""))
	team := catalog.AccessEntry{OrganizationID: first.ID, Role: "editor"}
	direct := catalog.AccessEntry{Email: c.Email, Role: "editor"}
	viewer := catalog.AccessEntry{OrganizationID: second.ID, Role: "viewer"}
	before := []catalog.AccessEntry{team, direct, viewer}
	state = accessResponse(t, confirmAccess(t, h, testToken, path, approvedAccess(t, state, before)))
	direct = state.Access[2]
	before[1] = direct
	next := []catalog.AccessEntry{viewer, direct}
	var grant string
	check := func(after string) catalog.WorkspaceAccess {
		result := accessResponse(t, call(h, "POST", path, approvedAccess(t, state, next)))
		if !slices.Equal(result.Effects, []catalog.AccessEffect{{GrantID: grant, Email: b.Email, Before: "editor", After: after}}) {
			t.Fatal(result)
		}
		return result
	}
	check("viewer")
	before = append(before, catalog.AccessEntry{Email: b.Email, Role: "editor"})
	state = accessResponse(t, confirmAccess(t, h, testToken, path, approvedAccess(t, state, before)))
	next = append(next, state.Access[2])
	grant = state.Access[2].GrantID
	check("editor")
	next = []catalog.AccessEntry{direct}
	check("")
	// The manager can keep or remove this grant after leaving a team.
	// No identities or overlap may be returned, even for a known recipient.
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE memberships SET role='admin' WHERE user_id=? AND organization_id=?", b.UserID, first.ID)
	sqlExec(t, db, "DELETE FROM memberships WHERE user_id=? AND organization_id=?", a.UserID, first.ID)
	state = accessResponse(t, call(h, "GET", path, ""))
	raw := expect(t, call(h, "POST", path, approvedAccess(t, state, next)), 200)
	if strings.Contains(raw, "effects") || strings.Contains(raw, b.UserID) {
		t.Fatal(raw)
	}
	var hidden catalog.WorkspaceAccess
	if err := json.Unmarshal([]byte(raw), &hidden); err != nil || !hash.MatchString(hidden.Preview) {
		t.Fatal(raw)
	}
	accessResponse(t, call(h, "PUT", path, approvedAccess(t, hidden, next)))
}

func TestAccessPreviewHonorsBlockAndReassignedAddress(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	manager := createTeam(t, h)
	otherTeam, err := h.catalog.CreateOrganization(t.Context(), a.UserID, "협력팀")
	if err != nil {
		t.Fatal(err)
	}
	inviteAndJoin(t, h, manager.ID)
	inviteAndJoin(t, h, otherTeam.ID)
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", manager.ID, ws)
	expect(t, call(h, "POST", changes, seed), 200)
	removalPath := fmt.Sprintf("%s/%s/members/%s", organizationsPath, manager.ID, b.UserID)
	commitMember(t, h, removalPath, reviewMember(t, h, removalPath, true), true, 200)
	path := prefix + "/access"
	current := accessResponse(t, call(h, "GET", path, ""))
	targets := []catalog.AccessEntry{{OrganizationID: otherTeam.ID, Role: "editor"}, {Email: c.Email, Role: "viewer"}}
	review := accessResponse(t, call(h, "POST", path, approvedAccess(t, current, targets)))
	if !slices.Equal(review.Effects, []catalog.AccessEffect{{Email: b.Email}, {Email: c.Email, After: "viewer"}}) {
		t.Fatal(review)
	}
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE users SET email='old@example.invalid' WHERE id=?", c.UserID)
	sqlExec(t, db, "INSERT INTO users VALUES(?,'replacement',?,1)", uid(834), c.Email)
	expect(t, call(h, "PUT", path, approvedAccess(t, review, targets)), 409)
	if got := accessResponse(t, call(h, "GET", path, "")); got.Revision != current.Revision {
		t.Fatal("failed verification changed access", got)
	}
}
