package main

import (
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func TestDocumentAndWorkspaceGrantsIndependent(t *testing.T) {
	for _, order := range []string{"document-first", "workspace-first"} {
		t.Run(order, func(t *testing.T) {
			h := serve(t, t.TempDir())
			b := login(t, h, "b", otherToken)
			expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")), document(11, 0, rankedLine(21, "8")))), 200)
			doc := documentCollaborators(10)
			changeSpace := func(role string) {
				path := prefix + "/access"
				previous := accessResponse(t, call(h, "GET", path, ""))
				entry := catalog.AccessEntry{Email: b.Email, Role: role}
				if len(previous.Access) != 0 {
					entry.GrantID = previous.Access[0].GrantID
				}
				accessResponse(t, confirmAccess(t, h, testToken, path, approvedAccess(t, previous, []catalog.AccessEntry{entry})))
			}
			changeDoc := func(role string) {
				expect(t, call(h, "PUT", doc, shareRequest(b.Email, role)), 200)
			}
			if order == "document-first" {
				changeDoc("editor")
				changeSpace("viewer")
			} else {
				changeSpace("viewer")
				changeDoc("editor")
			}
			check := func(direct, parent string) {
				t.Helper()
				roster := sharingRoster(t, call(h, "GET", doc, ""))
				if len(roster) != 2 || roster[1].UserID != b.UserID || roster[1].Role != direct || roster[1].WorkspaceRole != parent || roster[1].Inherited {
					t.Fatal("manager cannot change document grant", roster)
				}
				effective := sharingRoster(t, call(h, "GET", membersPath+"?document="+uid(10), ""))
				if len(effective) != 2 || effective[1].Role != "editor" {
					t.Fatal("incorrect effective role", effective)
				}
			}
			check("editor", "viewer")
			all := memberPage(t, h, "")
			if len(all.Workspaces) != 2 || all.Workspaces[0].ID != ws || all.Workspaces[0].Role != "viewer" || all.Workspaces[1].DocumentID != uid(10) {
				t.Fatal(all)
			}
			alias := spaces + "/" + all.Workspaces[1].ID
			expect(t, requestAs(h, otherToken, "POST", changes, op(2, folder(6))), 403)
			if raw := expect(t, requestAs(h, otherToken, "GET", alias+"/changes", ""), 200); strings.Contains(raw, uid(11)) {
				t.Fatal("adjacent document exposed", raw)
			}
			changeDoc("viewer")
			expect(t, requestAs(h, otherToken, "GET", alias, ""), 404)
			// Even the legacy sharing endpoint must preserve an explicit document grant.
			expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "editor")), 200)
			check("viewer", "editor")
			changeDoc("editor")
			check("editor", "editor")
			expect(t, call(h, "DELETE", doc+"/"+b.UserID, ""), 200)
			inherited := sharingRoster(t, call(h, "GET", doc, ""))
			if len(inherited) != 2 || !inherited[1].Inherited || inherited[1].Role != "editor" || inherited[1].WorkspaceRole != "" {
				t.Fatal(inherited)
			}
			changeSpace("viewer")
			if got := guestWorkspace(t, h, otherToken); got.Role != "viewer" || got.ID != ws {
				t.Fatal("document edit revived", got)
			}
			expect(t, requestAs(h, otherToken, "GET", alias, ""), 404)
		})
	}
}

func TestAccessReplacementIsAtomic(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", changes, seed), 200)
	path := prefix + "/access"
	state := accessResponse(t, call(h, "GET", path, ""))
	state = accessResponse(t, confirmAccess(t, h, testToken, path, accessBody(state.Revision, shareRequest(b.Email, "editor"))))
	targets := []catalog.AccessEntry{{Email: c.Email, Role: "viewer"}}
	body := approvedAccess(t, state, targets)
	expect(t, call(h, "PUT", path, body), 400)
	preview := accessResponse(t, call(h, "POST", path, body))
	if len(preview.Effects) != 2 || preview.Effects[0] != (catalog.AccessEffect{GrantID: state.Access[0].GrantID, Email: b.Email, Before: "editor"}) ||
		preview.Effects[1] != (catalog.AccessEffect{Email: c.Email, After: "viewer"}) {
		t.Fatal(preview)
	}
	expect(t, call(h, "PUT", path, approvedAccess(t, preview, nil)), 409)
	if got := guestWorkspace(t, h, otherToken); got.Role != "editor" {
		t.Fatal(got)
	}
	expect(t, requestAs(h, thirdToken, "GET", prefix, ""), 404)
	accessResponse(t, call(h, "PUT", path, approvedAccess(t, preview, targets)))
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	if got := guestWorkspace(t, h, thirdToken); got.Role != "viewer" {
		t.Fatal(got)
	}
}
