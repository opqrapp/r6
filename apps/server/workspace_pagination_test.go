package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func memberPage(t *testing.T, h *server, query string) workspacePage {
	t.Helper()
	raw := expect(t, requestAs(h, otherToken, "GET", spaces+query, ""), 200)
	var page workspacePage
	if err := json.Unmarshal([]byte(raw), &page, json.RejectUnknownMembers(true)); err != nil {
		t.Fatal(err)
	}
	return page
}

func TestWorkspacePageAfterLeavingEarlierOrganization(t *testing.T) {
	h := serve(t, t.TempDir())
	member := login(t, h, "b", otherToken)
	first := createTeam(t, h)
	members := organizationsPath + "/" + first.ID + "/members"
	expect(t, call(h, "PUT", members, `{"email":"b@example.invalid"}`), 200)
	var second catalog.Organization
	raw := expect(t, call(h, "POST", organizationsPath, `{"name":"두 번째"}`), 200)
	if err := json.Unmarshal([]byte(raw), &second); err != nil {
		t.Fatal(err)
	}
	expect(t, call(h, "PUT", organizationsPath+"/"+second.ID+"/members", `{"email":"b@example.invalid"}`), 200)

	register := func(n int, org string) string {
		t.Helper()
		body := fmt.Sprintf(`{"organizationID":%q,"name":"공간 %d","requestID":%q}`, org, n, uid(n))
		return defaultResult(t, call(h, "POST", spaces, body)).ID
	}
	var unpublished string
	for n := range catalog.PageSize {
		unpublished = register(n, first.ID)
	}
	last := register(catalog.PageSize, second.ID)
	expect(t, call(h, "POST", spaces+"/"+last+"/changes", strings.ReplaceAll(seed, ws, last)), 200)
	page := memberPage(t, h, "")
	if len(page.Workspaces) != 0 || page.NextCursor == "" || strings.Contains(page.NextCursor, unpublished) {
		t.Fatal("expected an empty page with no unpublished ID", page)
	}
	legacy := memberPage(t, h, fmt.Sprintf("?after=%d", catalog.PageSize))
	if len(legacy.Workspaces) != 1 || legacy.Workspaces[0].ID != last {
		t.Fatal("legacy cursor failed", legacy)
	}
	// A second device leaves while the first one is still loading the catalog.
	_ = login(t, h, "b", thirdToken)
	expect(t, requestAs(h, thirdToken, "DELETE", members+"/"+member.UserID, ""), 204)
	next := memberPage(t, h, "?after="+page.NextCursor)
	if len(next.Workspaces) != 1 || next.Workspaces[0].ID != last || next.NextCursor != "" {
		t.Fatal("leaving one organization hid a different organization's space", next)
	}
}

func TestWorkspacePageAcrossDocumentGrants(t *testing.T) {
	h := serve(t, t.TempDir())
	member := login(t, h, "b", otherToken)
	const count = catalog.PageSize + 2
	var docs []string
	for n := range count {
		docs = append(docs, document(n, 0, rankedLine(100+n, "8")))
	}
	expect(t, call(h, "POST", changes, op(1, docs...)), 200)
	for n := range count {
		expect(t, call(h, "PUT", documentCollaborators(n), shareRequest(member.Email, "viewer")), 200)
	}
	first := memberPage(t, h, "")
	if len(first.Workspaces) != catalog.PageSize || first.NextCursor == "" || strings.Contains(first.NextCursor, ws) {
		t.Fatal("expected a page of aliases with no source ID", first.NextCursor)
	}
	// Losing the grant right at the boundary must not shift the following aliases.
	boundary := first.Workspaces[catalog.PageSize-1]
	path := prefix + "/documents/" + boundary.DocumentID + "/collaborators/" + member.UserID
	expect(t, call(h, "DELETE", path, ""), 200)
	second := memberPage(t, h, "?after="+first.NextCursor)
	if len(second.Workspaces) != count-catalog.PageSize || second.NextCursor != "" {
		t.Fatal("incomplete final page", second)
	}
	seen := make(map[string]bool)
	for _, space := range append(first.Workspaces, second.Workspaces...) {
		if space.DocumentID == "" || seen[space.DocumentID] {
			t.Fatal("missing or duplicate document", space)
		}
		seen[space.DocumentID] = true
	}
}

func TestWorkspaceCursorValidation(t *testing.T) {
	h := serve(t, t.TempDir())
	for _, cursor := range []string{"", "1000001", "-1", "w0", "w1.", "w-1", "w1.bad", "w1&after=w2", "w9223372036854775808"} {
		expect(t, call(h, "GET", spaces+"?after="+cursor, ""), 400)
	}
}
