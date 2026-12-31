package main

import (
	"encoding/json/v2"
	"strings"
	"testing"
)

func TestArchiveWorkspaceNestedAndRetired(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	primary := defaultResult(t, call(h, "POST", defaultPath, ""))
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(document(10, 0, line(20, 0, "보관"))))), 200)
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(10)), 200)
	in := archiveRequest{Action: archivePreview, Workspace: ws}
	now := archiveCall(t, h, testToken, in, 200)
	if len(now) != 1 || now[0].RestoreCount != 2 || now[0].Count != 3 {
		t.Fatal(now)
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
	archived := storedItem(t, h)
	if archived.Kind != "workspace" || archived.RestoreCount != 2 || archived.Count != 3 || !strings.Contains(archived.Detail, "별도 보관 1개") {
		t.Fatal(archived)
	}
	in.Action = archivePurge
	in.Token = now[0].Token
	archiveCall(t, h, testToken, in, 409)
	in.Token = archived.Token
	in.Workspace = primary.ID
	archiveCall(t, h, testToken, in, 409)
	in.Workspace = ws
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false}`), 200)
	if doc := storedItem(t, h); doc.ID != uid(10) {
		t.Fatal(doc)
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":2,"deleted":true}`), 200)
	archiveCall(t, h, testToken, in, 409)
	in.Token = storedItem(t, h).Token
	archiveCall(t, h, testToken, in, 200)
	h = serve(t, root)
	archiveCall(t, h, testToken, in, 404)
	expect(t, call(h, "PATCH", prefix, `{"revision":3,"deleted":false}`), 404)
	expect(t, call(h, "GET", prefix, ""), 404)
	if len(managementList(t, h, "?trash=1")) != 0 || len(archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)) != 0 {
		t.Fatal("retired workspace reappeared")
	}
	ids := archiveCall(t, h, testToken, archiveRequest{Action: archiveRetired}, 200)
	if len(ids) != 1 || ids[0].Workspace != ws || ids[0].Name != "" {
		t.Fatal(ids)
	}
	login(t, h, "b", otherToken)
	if len(archiveCall(t, h, otherToken, archiveRequest{Action: archiveRetired}, 200)) != 0 {
		t.Fatal("other account learned retired ID")
	}
}

func TestArchiveWorkspaceBlocksOtherUsersPrivateDocuments(t *testing.T) {
	h := serve(t, t.TempDir())
	guest := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", defaultPath, ""), 200)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(guest.Email, "viewer")), 200)
	expect(t, requestAs(h, otherToken, "POST", tabsPath+"/"+uid(71), tabChange(56, 0, "write", "개인 문서")), 200)
	expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
	item := storedItem(t, h)
	raw, err := json.Marshal(archiveRequest{Action: archivePurge, Workspace: ws, Token: item.Token})
	if err != nil {
		t.Fatal(err)
	}
	if reply := expect(t, call(h, "POST", archivePath, string(raw)), 409); reply != `{"error":"archive-private"}` {
		t.Fatal(reply)
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false}`), 200)
	expect(t, requestAs(h, otherToken, "GET", tabsPath+"/"+uid(71), ""), 200)
}

func TestArchiveLocalWorkspaceAndInvalidRequests(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	local, err := newHandler(root, true)
	if err != nil {
		t.Fatal(err)
	}
	local.catalog = h.catalog
	for _, body := range []string{`{"action":"empty"}`, `{"action":"retired","id":"bad"}`, `{"action":"purge"}`, `{"action":"archive"}`, `{"action":"list","token":"ignored"}`} {
		expect(t, call(local, "POST", archivePath, body), 400)
	}
	expect(t, call(local, "PATCH", prefix, `{"revision":0,"deleted":true}`), 409)
	expect(t, call(local, "PATCH", moveToOther, `{"revision":0,"deleted":true}`), 200)
	item := storedItem(t, local)
	if item.Workspace != other || item.Count != 1 {
		t.Fatal(item)
	}
	archiveCall(t, local, testToken, archiveRequest{Action: archivePurge, Workspace: other, Token: item.Token}, 200)
	expect(t, call(local, "PATCH", moveToOther, `{"revision":1,"deleted":false}`), 404)
	ids := archiveCall(t, local, testToken, archiveRequest{Action: archiveRetired}, 200)
	if len(ids) != 1 || ids[0].Workspace != other {
		t.Fatal(ids)
	}
}

func TestArchiveWorkspaceTokenBindsChangesAndAudience(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", defaultPath, ""), 200)
	expect(t, call(h, "POST", changes, op(1, folder(1))), 200)
	preview := func() string {
		return archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws}, 200)[0].Token
	}
	patch := func(token string, status int) {
		expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true,"token":"`+token+`"}`), status)
	}
	old := preview()
	expect(t, call(h, "POST", changes, op(2, folder(2))), 200)
	patch(old, 409)
	token := preview()
	patch(token, 200)
	patch(token, 200)
	archived := storedItem(t, h)
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	sqlExec(t, fixtureDB(t, h), "INSERT INTO memberships VALUES(?,?,'member')", b.UserID, a.PersonalOrganizationID)
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false,"token":"`+archived.Token+`"}`), 409)
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false,"token":"`+storedItem(t, h).Token+`"}`), 200)
}

func TestArchiveWorkspaceCountsOnlyRestorableExternalGrants(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	guest := login(t, h, "b", otherToken)
	viewer := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", defaultPath, ""), 200)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	preview := func(n int) archiveItem {
		t.Helper()
		item := archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws}, 200)[0]
		if item.Shared != n {
			t.Fatalf("preview %+v, expected %d", item, n)
		}
		return item
	}
	preview(0)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "editor")), 200)
	alias := spaces + "/" + guestWorkspace(t, h, otherToken).ID
	preview(1)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(viewer.Email, "viewer")), 200)
	stale := preview(2)
	// Changing a role must invalidate confirmation even if the total is unchanged.
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(viewer.Email, "editor")), 200)
	patch := func(item archiveItem, status int) {
		t.Helper()
		expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true,"token":"`+item.Token+`"}`), status)
	}
	patch(stale, 409)
	// A member with an obsolete direct grant is not an external recipient.
	db := fixtureDB(t, h)
	sqlExec(t, db, "INSERT INTO grants VALUES(?,?, '',?,'viewer')", uid(91), ws, owner.UserID)
	patch(preview(2), 200)
	archived := storedItem(t, h)
	if archived.Shared != 2 {
		t.Fatal(archived)
	}
	for token, path := range map[string]string{otherToken: alias, thirdToken: prefix} {
		expect(t, requestAs(h, token, "GET", path+"/entries", ""), 404)
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false,"token":"`+archived.Token+`"}`), 200)
	for token, path := range map[string]string{otherToken: alias, thirdToken: prefix} {
		expect(t, requestAs(h, token, "GET", path+"/entries", ""), 200)
	}
}
