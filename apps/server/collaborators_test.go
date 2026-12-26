package main

import (
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

const collaboratorsPath = prefix + "/collaborators"

func documentCollaborators(doc int) string {
	return prefix + "/documents/" + uid(doc) + "/collaborators"
}

func shareRequest(email, role string) string {
	return fmt.Sprintf(`{"email":%q,"role":%q}`, email, role)
}

func sharingRoster(t *testing.T, response *httptest.ResponseRecorder) []catalog.Collaborator {
	t.Helper()
	raw := expect(t, response, 200)
	var list collaboratorList
	if err := json.Unmarshal([]byte(raw), &list); err != nil {
		t.Fatal(err, raw)
	}
	return list.Collaborators
}

func guestWorkspace(t *testing.T, h *server, token string) catalog.Workspace {
	t.Helper()
	raw := expect(t, requestAs(h, token, "GET", spaces, ""), 200)
	var page workspacePage
	if err := json.Unmarshal([]byte(raw), &page); err != nil || len(page.Workspaces) != 1 {
		t.Fatal(err, raw)
	}
	return page.Workspaces[0]
}

func TestWorkspaceRolesAndIsolation(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	owner := login(t, h, "a", testToken)
	editor := login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	grant := shareRequest(" B@EXAMPLE.invalid ", "editor")
	expect(t, call(h, "PUT", collaboratorsPath, grant), 404) // Not yet published.
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	expect(t, call(h, "POST", spaces+"/"+other+"/changes", strings.ReplaceAll(seed, ws, other)), 200)
	expect(t, requestAs(h, otherToken, "GET", collaboratorsPath, ""), 404)
	for _, body := range []string{shareRequest("b@example.invalid", "owner"), shareRequest("bad@address@test", "editor"),
		shareRequest("missing", "editor"), shareRequest("b@example.invalid", "admin"), `{"userID":"guest"}`} {
		expect(t, call(h, "PUT", collaboratorsPath, body), 400)
	}
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest("a@example.invalid", "viewer")), 409)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest("unknown@example.invalid", "viewer")), 404)
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE users SET email_verified=0 WHERE id=?", editor.UserID)
	expect(t, call(h, "PUT", collaboratorsPath, grant), 404)
	sqlExec(t, db, "UPDATE users SET email_verified=1 WHERE id=?", editor.UserID)
	for range 2 {
		if len(sharingRoster(t, call(h, "PUT", collaboratorsPath, grant))) != 2 {
			t.Fatal("grant retry changed roster")
		}
	}
	h = serve(t, root)
	if got := guestWorkspace(t, h, otherToken); got.ID != ws || got.Role != "editor" ||
		got.CanManage || got.IsDefault || got.CanMigrateLocalV2 || got.DocumentID != "" {
		t.Fatalf("guest received excessive privileges: %+v", got)
	}
	org := owner.PersonalOrganizationID
	if legacy := expect(t, requestAs(h, otherToken, "GET", "/v1/me", ""), 200); strings.Contains(legacy, org) ||
		strings.Contains(legacy, `"role":"guest"`) {
		t.Fatal("sharing broke the profile expected by an older app")
	}
	for _, invalid := range []string{"?sharing=0", "?sharing=1&sharing=1"} {
		expect(t, requestAs(h, otherToken, "GET", "/v1/me"+invalid, ""), 400)
	}
	raw := expect(t, requestAs(h, otherToken, "GET", "/v1/me?sharing=1", ""), 200)
	if !strings.Contains(raw, org) || !strings.Contains(raw, `"role":"guest"`) {
		t.Fatal(raw)
	}
	raw = expect(t, requestAs(h, otherToken, "GET", spaces+"?organization="+org, ""), 200)
	if strings.Contains(raw, other) || !strings.Contains(raw, ws) {
		t.Fatal(raw)
	}
	create := fmt.Sprintf(`{"organizationID":%q,"name":"금지","requestID":%q}`, org, uid(99))
	expect(t, requestAs(h, otherToken, "POST", spaces, create), 404)
	expect(t, requestAs(h, otherToken, "PATCH", prefix, `{"revision":0,"name":"금지"}`), 404)
	expect(t, requestAs(h, otherToken, "GET", spaces+"/"+other, ""), 404)
	expect(t, requestAs(h, thirdToken, "GET", collaboratorsPath, ""), 404)
	expect(t, requestAs(h, otherToken, "PUT", collaboratorsPath, shareRequest("c@example.invalid", "viewer")), 403)
	expect(t, requestAs(h, otherToken, "DELETE", collaboratorsPath+"/"+owner.UserID, ""), 403)
	expect(t, call(h, "PUT", documentCollaborators(10), grant), 409)
	for _, m := range sharingRoster(t, requestAs(h, otherToken, "GET", documentCollaborators(10), "")) {
		if !m.Inherited {
			t.Fatal("workspace access was not marked inherited")
		}
	}
	expect(t, requestAs(h, otherToken, "POST", changes, op(2, folder(2))), 200)
	path := prefix + "/assets/" + checksum("data")
	expect(t, requestAs(h, otherToken, "PUT", path, "data"), 204)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(editor.Email, "viewer")), 200)
	if guestWorkspace(t, h, otherToken).Role != "viewer" {
		t.Fatal("role change not applied")
	}
	expect(t, requestAs(h, otherToken, "GET", path, ""), 200)
	expect(t, requestAs(h, otherToken, "POST", changes, op(3, folder(3))), 403)
	expect(t, requestAs(h, otherToken, "PUT", path, "data"), 403)
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() { result <- requestAs(h, otherToken, "GET", changes+"?after=2&wait=20", "") }()
	waitForSubscriber(t, h, filepath.Join(h.root, ws))
	expect(t, call(h, "DELETE", collaboratorsPath+"/"+editor.UserID, ""), 200)
	select {
	case response := <-result:
		expect(t, response, 404)
	case <-time.After(3 * time.Second):
		t.Fatal("revocation did not wake subscriber")
	}
	for _, path := range []string{changes, prefix, collaboratorsPath, prefix + "/entries", path} {
		expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	}
	if raw := expect(t, requestAs(h, otherToken, "GET", "/v1/me?sharing=1", ""), 200); strings.Contains(raw, org) {
		t.Fatal("guest organization survived revocation")
	}
}

// Pause an authorized upload between the initial ACL check and its commit.
func pendingUpload(t *testing.T, h *server, token, method, path, data string) func(int) {
	t.Helper()
	reader, writer := io.Pipe()
	t.Cleanup(func() { writer.Close() })
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Authorization", "Bearer "+token)
	req.ContentLength = int64(len(data))
	done := make(chan *httptest.ResponseRecorder, 1)
	go func() {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		reader.Close()
		done <- w
	}()
	if _, err := io.WriteString(writer, data[:1]); err != nil {
		t.Fatal(err)
	}
	return func(status int) {
		t.Helper()
		if _, err := io.WriteString(writer, data[1:]); err != nil {
			t.Fatal(err)
		}
		writer.Close()
		expect(t, <-done, status)
	}
}

func TestRoleChangeDuringUpload(t *testing.T) {
	for _, asset := range []bool{false, true} {
		h := serve(t, t.TempDir())
		b := login(t, h, "b", otherToken)
		expect(t, call(h, "POST", changes, seed), 200)
		expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "editor")), 200)
		method, path, data := "POST", changes, op(2, folder(2))
		if asset {
			data = "asset"
			method, path = "PUT", prefix+"/assets/"+checksum(data)
		}
		finish := pendingUpload(t, h, otherToken, method, path, data)
		expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "viewer")), 200)
		finish(403)
		if len(events(t, h, 0).Events) != 1 {
			t.Fatal("read-only guest wrote a change")
		}
		if asset {
			expect(t, call(h, "HEAD", path, ""), 404)
		}
	}
}

func TestSeparateDocumentGrantsDoNotConferMembership(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	source := op(1, document(10, 0, rankedLine(20, "8")), document(11, 0, rankedLine(21, "8")))
	expect(t, call(h, "POST", changes, source), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	expect(t, call(h, "PUT", documentCollaborators(11), shareRequest(b.Email, "editor")), 200)
	expect(t, call(h, "PUT", documentCollaborators(11), shareRequest(c.Email, "viewer")), 200)
	var page workspacePage
	raw := expect(t, requestAs(h, otherToken, "GET", spaces, ""), 200)
	if err := json.Unmarshal([]byte(raw), &page); err != nil || len(page.Workspaces) != 2 {
		t.Fatal("incorrect document access", raw, err)
	}
	read, edit := page.Workspaces[0], page.Workspaces[1]
	if read.DocumentID != uid(10) {
		read, edit = edit, read
	}
	if read.Role != "viewer" || edit.Role != "editor" || read.ID == edit.ID {
		t.Fatal("document permissions were combined")
	}
	viewer := spaces + "/" + read.ID
	editor := spaces + "/" + edit.ID
	if list := sharingRoster(t, requestAs(h, otherToken, "GET", viewer+"/collaborators", "")); len(list) != 2 {
		t.Fatal("viewer received another document's collaborators")
	}
	if list := sharingRoster(t, requestAs(h, otherToken, "GET", editor+"/collaborators", "")); len(list) != 3 {
		t.Fatal("editor did not receive their own roster")
	}
	expect(t, requestAs(h, otherToken, "GET", editor+"/documents/"+uid(10)+"/collaborators", ""), 404)
	expect(t, requestAs(h, otherToken, "PUT", editor+"/collaborators", shareRequest(c.Email, "editor")), 403)
	expect(t, requestAs(h, otherToken, "POST", editor+"/presence", presenceJSON(2, 10, 20, "editing")), 404)
	expect(t, requestAs(h, otherToken, "POST", editor+"/changes", forAlias(op(2, document(10, 1, rankedLine(20, "8"))), edit.ID)), 403)
	expect(t, requestAs(h, otherToken, "DELETE", viewer+"/collaborators/"+b.UserID, ""), 204)
	if guestWorkspace(t, h, otherToken).ID != edit.ID {
		t.Fatal("leaving one document revoked the other")
	}
	var memberships int
	err := fixtureDB(t, h).QueryRow("SELECT count(*) FROM memberships WHERE user_id=? AND organization_id=?",
		b.UserID, owner.PersonalOrganizationID).Scan(&memberships)
	if err != nil || memberships != 0 {
		t.Fatal("a collaborator was added to the organization", err)
	}
}

func TestSharingRetryKeepsLiveSelection(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	editor := shareRequest(b.Email, "editor")
	revoke := collaboratorsPath + "/" + b.UserID
	join := func(scope string) {
		t.Helper()
		expect(t, call(h, "PUT", scope, editor), 200)
		path := spaces + "/" + guestWorkspace(t, h, otherToken).ID + "/presence"
		cursor := anchoredPresence(presenceJSON(2, 10, 20, "editing"))
		expect(t, requestAs(h, otherToken, "POST", path, cursor), 200)
	}
	check := func(want int) {
		t.Helper()
		owner := presenceJSON(1, 10, 20, "viewing")
		peers := presenceResponse(t, call(h, "POST", prefix+"/presence", owner)).Participants
		if len(peers) != want || want == 1 && (peers[0].UserID != b.UserID || peers[0].EndAnchor == nil) {
			t.Fatalf("want %d live selections, got %+v", want, peers)
		}
	}
	join(collaboratorsPath)
	check(1)
	expect(t, call(h, "PUT", collaboratorsPath, editor), 200)
	check(1)
	expect(t, call(h, "DELETE", revoke, ""), 200)
	check(0)

	doc := documentCollaborators(10)
	join(doc)
	check(1)
	// The earlier workspace removal can be retried after a new document invitation.
	expect(t, call(h, "DELETE", revoke, ""), 200)
	check(1)
	expect(t, call(h, "PUT", doc, editor), 200)
	check(1)
	expect(t, call(h, "PUT", doc, shareRequest(b.Email, "viewer")), 200)
	check(0)
}
