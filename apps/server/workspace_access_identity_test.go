package main

import (
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func TestAccessGrantIdentity(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", changes, seed), 200)
	path := prefix + "/access"
	read := func() catalog.WorkspaceAccess { return accessResponse(t, call(h, "GET", path, "")) }
	state := read()
	apply := func(entries ...catalog.AccessEntry) {
		t.Helper()
		state = accessResponse(t, confirmAccess(t, h, testToken, path, approvedAccess(t, state, entries)))
	}
	apply(catalog.AccessEntry{Email: b.Email, Role: "viewer"}, catalog.AccessEntry{Email: c.Email, Role: "viewer"})
	first, second := state.Access[0], state.Access[1]
	if first.Email != b.Email || first.GrantID == "" || second.GrantID == "" || first.GrantID == second.GrantID {
		t.Fatal(state)
	}
	reject := func(entry catalog.AccessEntry, status int) {
		t.Helper()
		expect(t, call(h, "POST", path, approvedAccess(t, state, []catalog.AccessEntry{entry})), status)
	}
	reject(catalog.AccessEntry{Email: b.Email, Role: "editor"}, 409)
	reject(catalog.AccessEntry{GrantID: "bad", Email: b.Email, Role: "viewer"}, 400)
	reject(catalog.AccessEntry{GrantID: second.GrantID, Email: b.Email, Role: "viewer"}, 409)
	reject(catalog.AccessEntry{GrantID: uid(555), Email: b.Email, Role: "viewer"}, 409)
	other := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"다른 공간","access":[%s]}`, owner.PersonalOrganizationID, uid(666), shareRequest(b.Email, "viewer"))
	foreign := defaultResult(t, call(h, "POST", spaces, other))
	otherPath := spaces + "/" + foreign.ID
	expect(t, call(h, "POST", otherPath+"/changes", strings.ReplaceAll(seed, ws, foreign.ID)), 200)
	reject(accessResponse(t, call(h, "GET", otherPath+"/access", "")).Access[0], 409)

	db := fixtureDB(t, h)
	sqlExec(t, db, "INSERT INTO users VALUES(?,'duplicate',?,1)", uid(834), b.Email)
	apply(first)
	if len(state.Access) != 1 || state.Access[0] != first {
		t.Fatal(state)
	}
	expect(t, requestAs(h, thirdToken, "GET", prefix, ""), 404)
	reject(catalog.AccessEntry{Email: b.Email, Role: "viewer"}, 409)
	reject(second, 409)
	apply(first, catalog.AccessEntry{Email: c.Email, Role: "viewer"})
	second = state.Access[1]
	stale := accessResponse(t, call(h, "POST", path, approvedAccess(t, state, []catalog.AccessEntry{first})))
	sqlExec(t, db, "UPDATE users SET email=? WHERE id=?", b.Email, c.UserID)
	expect(t, call(h, "PUT", path, approvedAccess(t, stale, []catalog.AccessEntry{first})), 409)
	state = read()
	reject(second, 409)
	second.Email = b.Email
	second.Role = "editor"
	targets := []catalog.AccessEntry{first, second}
	preview := accessResponse(t, call(h, "POST", path, approvedAccess(t, state, targets)))
	if len(preview.Effects) != 1 || preview.Effects[0].GrantID != second.GrantID {
		t.Fatal(preview)
	}
	state = accessResponse(t, call(h, "PUT", path, approvedAccess(t, preview, targets)))
	if state.Access[0].GrantID >= state.Access[1].GrantID {
		t.Fatal("unstable tie order", state)
	}
	if got := defaultResult(t, requestAs(h, otherToken, "GET", prefix, "")); got.Role != "viewer" {
		t.Fatal(got)
	}
	if got := defaultResult(t, requestAs(h, thirdToken, "GET", prefix, "")); got.Role != "editor" {
		t.Fatal(got)
	}
	apply(second)
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	sqlExec(t, db, "UPDATE users SET email_verified=0 WHERE id=?", c.UserID)
	state = read()
	if strings.Contains(state.Access[0].Email, "@") {
		t.Fatal("unverified email exposed", state)
	}
	apply(state.Access[0])
}
