package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func TestGuestLeaveAndReinvitation(t *testing.T) {
	for _, documentOnly := range []bool{true, false} {
		root := t.TempDir()
		h := serve(t, root)
		owner := login(t, h, "a", testToken)
		b := login(t, h, "b", otherToken)
		c := login(t, h, "c", thirdToken)
		first := op(1, document(10, 0, rankedLine(20, "8")))
		expect(t, call(h, "POST", changes, first), 200)
		path := collaboratorsPath
		if documentOnly {
			path = documentCollaborators(10)
		}
		expect(t, call(h, "PUT", path, shareRequest(b.Email, "viewer")), 200)
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "editor")), 200)
		view := guestWorkspace(t, h, otherToken)
		otherView := guestWorkspace(t, h, thirdToken)
		alias := spaces + "/" + view.ID
		leave := alias + "/collaborators/" + b.UserID
		expect(t, call(h, "DELETE", collaboratorsPath+"/"+owner.UserID, ""), 409)
		expect(t, requestAs(h, otherToken, "DELETE", alias+"/collaborators/"+c.UserID, ""), 403)
		expect(t, requestAs(h, otherToken, "DELETE", alias+"/documents/"+uid(10)+"/collaborators/"+b.UserID, ""), 403)
		if !documentOnly {
			expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 409)
		}
		update := fmt.Sprintf(`{"userID":%q,"email":%q,"role":"editor"}`, b.UserID, b.Email)
		expect(t, call(h, "PUT", path, update), 200)
		if granted := guestWorkspace(t, h, otherToken); granted.ID != view.ID || granted.Role != "editor" {
			t.Fatal("role change from the current roster failed")
		}
		if raw := expect(t, requestAs(h, otherToken, "DELETE", leave, ""), 204); raw != "" {
			t.Fatal("unexpected response after leaving", raw)
		}
		expect(t, call(h, "PUT", path, update), 409)
		for _, endpoint := range []string{alias, alias + "/changes", alias + "/entries", alias + "/collaborators"} {
			expect(t, requestAs(h, otherToken, "GET", endpoint, ""), 404)
		}
		if raw := expect(t, requestAs(h, otherToken, "GET", "/v1/me?sharing=1", ""), 200); strings.Contains(raw, owner.PersonalOrganizationID) {
			t.Fatal("left organization still visible")
		}
		row := strings.Replace(rankedLine(20, "8"), "본문", "공유 중단 중", 1)
		expect(t, call(h, "POST", changes, op(2, document(10, 1, row))), 200)
		expect(t, call(h, "POST", changes, op(3, document(10, 2, rankedLine(20, "8")))), 200)
		h = serve(t, root)
		if len(projectedPage(t, h, thirdToken, otherView.ID, 0).Events) != 3 {
			t.Fatal("leaving removed another guest's stream")
		}
		expect(t, call(h, "PUT", path, shareRequest(b.Email, "editor")), 200)
		back := guestWorkspace(t, h, otherToken)
		if documentOnly {
			if back.ID == view.ID {
				t.Fatal("old alias remained active")
			}
			expect(t, requestAs(h, otherToken, "DELETE", leave, ""), 404)
			p := projectedPage(t, h, otherToken, back.ID, 0)
			if len(p.Events) != 1 || strings.Contains(p.Events[0].Payload, "공유 중단 중") {
				t.Fatal("returning guest can read an old private revision")
			}
		} else {
			if back.ID != view.ID || back.ID != ws {
				t.Fatal("workspace ID changed")
			}
			if raw := expect(t, requestAs(h, otherToken, "GET", alias+"/changes?after=1", ""), 200); !strings.Contains(raw, "공유 중단 중") {
				t.Fatal("workspace stream could not resume")
			}
		}
		if len(events(t, h, 0).Events) != 3 {
			t.Fatal("sharing rewrote the source history")
		}
	}
}

func TestWorkspaceTrashSuspendsAllGrants(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", defaultPath, ""), 200) // The primary workspace cannot be trashed.
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(c.Email, "viewer")), 200)
	alias := guestWorkspace(t, h, otherToken).ID
	expect(t, requestAs(h, otherToken, "POST", spaces+"/"+alias+"/presence", presenceJSON(2, 10, 20, "editing")), 200)
	expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
	for token, id := range map[string]string{otherToken: alias, thirdToken: ws} {
		base := spaces + "/" + id
		for _, endpoint := range []string{base, base + "/changes", base + "/collaborators", base + "/entries"} {
			expect(t, requestAs(h, token, "GET", endpoint, ""), 404)
		}
		expect(t, requestAs(h, token, "POST", base+"/presence", presenceJSON(2, 10, 20, "idle")), 404)
		for _, query := range []string{"", "?trash=1"} {
			if body := expect(t, requestAs(h, token, "GET", spaces+query, ""), 200); body != `{"workspaces":[]}` {
				t.Fatal(body)
			}
		}
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":1,"deleted":false}`), 200)
	if guestWorkspace(t, h, otherToken).ID != alias || guestWorkspace(t, h, thirdToken).ID != ws {
		t.Fatal("restore did not preserve grants")
	}
	p := presenceResponse(t, call(h, "POST", prefix+"/presence", presenceJSON(1, 10, 20, "viewing")))
	if len(p.Participants) != 0 {
		t.Fatal("restoration resurrected an old cursor")
	}
}

func TestFailedDocumentSnapshotDoesNotPublish(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	usage := h.quota.usage[a.PersonalOrganizationID]
	used := usage.used
	usage.used = maxOrganizationBytes
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 507)
	if raw := expect(t, requestAs(h, otherToken, "GET", spaces, ""), 200); raw != `{"workspaces":[]}` {
		t.Fatal("a failed snapshot leaked an invitation", raw)
	}
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var count int
	if err := db.QueryRow("SELECT count(*) FROM projections").Scan(&count); err != nil || count != 0 {
		t.Fatal("a failed grant kept a stale projection", count, err)
	}
	usage.used = used
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	guestWorkspace(t, h, otherToken)
}

func TestInterruptedRevocationCleanup(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	for _, email := range []string{b.Email, c.Email} {
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(email, "editor")), 200)
	}
	removed := guestWorkspace(t, h, otherToken)
	retained := guestWorkspace(t, h, thirdToken)
	// Simulate shutdown between committing the revocation and dropping the
	// old alias from the separately backed-up workspace database.
	if _, err := h.catalog.LeaveShare(t.Context(), b.UserID, removed.ID); err != nil {
		t.Fatal(err)
	}
	h = serve(t, root)
	expect(t, requestAs(h, otherToken, "GET", spaces+"/"+removed.ID+"/changes", ""), 404)
	expect(t, call(h, "POST", changes, op(2, document(10, 1, rankedLine(20, "8")))), 200)
	if len(projectedPage(t, h, thirdToken, retained.ID, 0).Events) != 2 {
		t.Fatal("removed a valid projection during cleanup")
	}
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var count int
	if err := db.QueryRow("SELECT count(*) FROM projections").Scan(&count); err != nil || count != 1 {
		t.Fatal("still extending a revoked projection after restart", count, err)
	}
	used, err := h.countBytes(t.Context(), a.PersonalOrganizationID)
	if err != nil || h.quota.usage[a.PersonalOrganizationID].used != used {
		t.Fatal("incorrect quota after cleanup", used, err)
	}
}

func TestLongTitleDoesNotChangeSharedDocument(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	title := strings.Repeat("한", 100)
	note := strings.Replace(document(10, 0, rankedLine(20, "8")), "문서 10", title, 1)
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(note))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	view := guestWorkspace(t, h, otherToken)
	entries := expect(t, requestAs(h, otherToken, "GET", spaces+"/"+view.ID+"/entries", ""), 200)
	first := projectedPage(t, h, otherToken, view.ID, 0).Events[0]
	if !validWorkspaceName(view.Name) || !strings.Contains(entries, title) ||
		!strings.Contains(first.Payload, title) || strings.Contains(entries, uid(101)) {
		t.Fatal("projected title or parent disagrees with its sync stream")
	}
}

func TestProjectionStartsAtInvitationAndRejectsRevokedUpload(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	write := func(number, base int, text string) string {
		row := strings.Replace(rankedLine(20, "8"), "본문", text, 1)
		return op(number, document(10, base, row))
	}
	expect(t, call(h, "POST", changes, write(1, 0, "초대 시점")), 200)
	finishOwner := pendingUpload(t, h, testToken, "POST", changes, write(2, 1, "업로드 완료"))
	invite := func() string {
		t.Helper()
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
		return guestWorkspace(t, h, otherToken).ID
	}
	first := invite()
	finishOwner(200)
	seen := projectedPage(t, h, otherToken, first, 0).Events
	if len(seen) != 2 || !strings.Contains(seen[0].Payload, "초대 시점") || !strings.Contains(seen[1].Payload, "업로드 완료") {
		t.Fatal("the snapshot skipped or duplicated a concurrent write")
	}
	stale := forAlias(write(3, 2, "권한 회수 전 시작한 편집"), first)
	finishGuest := pendingUpload(t, h, otherToken, "POST", spaces+"/"+first+"/changes", stale)
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	next := invite()
	finishGuest(404)
	seen = projectedPage(t, h, otherToken, next, 0).Events
	if first == next || len(seen) != 1 || !strings.Contains(seen[0].Payload, "업로드 완료") || len(events(t, h, 0).Events) != 2 {
		t.Fatal("an old upload resumed under a later invitation")
	}
}
