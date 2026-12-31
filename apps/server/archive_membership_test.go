package main

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestArchiveRetiredSpacesDoNotPreventMemberDeparture(t *testing.T) {
	for _, mode := range []string{"remove", "leave"} {
		t.Run(mode, func(t *testing.T) {
			h := serve(t, t.TempDir())
			team := createTeam(t, h)
			admin := login(t, h, "a", testToken)
			member := login(t, h, "b", otherToken)
			db := fixtureDB(t, h)
			sqlExec(t, db, "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
			sqlExec(t, db, `WITH RECURSIVE batch(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM batch WHERE n<513)
     INSERT INTO workspaces SELECT printf('A0000000-0000-4000-8000-%012d',n),?,'퇴역',?,printf('retired%d',n) FROM batch`, team.ID, admin.UserID)
			sqlExec(t, db, "INSERT INTO workspace_metadata SELECT id,name,1,1 FROM workspaces WHERE request_id LIKE 'retired%'")
			sqlExec(t, db, "INSERT INTO purged_workspaces SELECT id FROM workspaces WHERE request_id LIKE 'retired%'")
			inviteAndJoin(t, h, team.ID)
			expect(t, call(h, "POST", changes, seed), 200)
			expect(t, requestAs(h, otherToken, "POST", tabsPath+"/"+uid(71), tabChange(56, 0, "write", "보존할 개인 문서")), 200)
			expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
			archiveCall(t, h, testToken, archiveRequest{Action: archivePurge, Workspace: ws, Token: storedItem(t, h).Token}, 409)
			token, status := testToken, 200
			if mode == "leave" {
				token, status = otherToken, 204
			}
			expect(t, requestAs(h, token, "DELETE", organizationsPath+"/"+team.ID+"/members/"+member.UserID, ""), status)
			expect(t, requestAs(h, otherToken, "GET", organizationsPath+"/"+team.ID+"/members", ""), 404)
			archiveCall(t, h, testToken, archiveRequest{Action: archivePurge, Workspace: ws, Token: storedItem(t, h).Token}, 200)
			assertOldDraft(t, h, ws, member.UserID)
		})
	}
}

func assertOldDraft(t *testing.T, h *server, scope, author string) {
	t.Helper()
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var data []byte
	err = db.QueryRow("SELECT data FROM private_tabs WHERE workspace=? AND author=? AND id=?", scope, author, uid(71)).Scan(&data)
	if err != nil || string(data) != "보존할 개인 문서" {
		t.Fatal("lost original private data", err)
	}
}

func TestArchiveRevokedGuestDraftDoesNotBlockPurge(t *testing.T) {
	h := serve(t, t.TempDir())
	guest := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", defaultPath, ""), 200)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "문서")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
	alias := guestWorkspace(t, h, otherToken).ID
	expect(t, requestAs(h, otherToken, "POST", spaces+"/"+alias+"/private-tabs/"+uid(71), tabChange(56, 0, "write", "보존할 개인 문서")), 200)
	expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
	archiveCall(t, h, testToken, archiveRequest{Action: archivePurge, Workspace: ws, Token: storedItem(t, h).Token}, 409)
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false}`), 200)
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+guest.UserID, ""), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
	if guestWorkspace(t, h, otherToken).ID == alias {
		t.Fatal("stale alias reused")
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":2,"deleted":true}`), 200)
	archiveCall(t, h, testToken, archiveRequest{Action: archivePurge, Workspace: ws, Token: storedItem(t, h).Token}, 200)
	assertOldDraft(t, h, alias, guest.UserID)
}

func TestArchiveSameNamesHaveDistinctNumbersAndNestedCount(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", defaultPath, ""), 200)
	for _, id := range []string{ws, other} {
		expect(t, call(h, "POST", spaces+"/"+id+"/changes", forAlias(op(1, folder(1), underFolder(document(10, 0, line(20, 0, "문서")))), id)), 200)
		in := archiveRequest{Action: archivePreview, Workspace: id, ID: uid(101)}
		in.Token = archiveCall(t, h, testToken, in, 200)[0].Token
		in.Action = archiveMove
		archiveCall(t, h, testToken, in, 200)
	}
	check := func(nested int) {
		t.Helper()
		items := archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)
		if len(items) != 2 || items[0].Name != items[1].Name || items[0].Detail == items[1].Detail {
			t.Fatal(items)
		}
		for _, item := range items {
			if item.Nested != nested || !strings.Contains(item.Detail, "보관 번호 #") {
				t.Fatal(item)
			}
		}
	}
	check(0)
	for _, path := range []string{prefix, moveToOther} {
		expect(t, call(h, "PATCH", path, `{"revision":0,"deleted":true}`), 200)
	}
	check(1)
}
