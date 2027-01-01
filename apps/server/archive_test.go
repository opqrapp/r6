package main

import (
	"encoding/json/v2"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

const archivePath = "/v1/archive"

func archiveCall(t *testing.T, h *server, token string, in archiveRequest, status int) []archiveItem {
	t.Helper()
	raw, err := json.Marshal(in)
	if err != nil {
		t.Fatal(err)
	}
	out := expect(t, requestAs(h, token, "POST", archivePath, string(raw)), status)
	if status != 200 {
		return nil
	}
	var result archiveResponse
	if err = json.Unmarshal([]byte(out), &result, json.RejectUnknownMembers(true)); err != nil || result.Items == nil {
		t.Fatal(err, out)
	}
	return result.Items
}

func reviewedArchive(t *testing.T, h *server, id string) archiveRequest {
	t.Helper()
	in := archiveRequest{Action: archivePreview, Workspace: ws, ID: id}
	list := archiveCall(t, h, testToken, in, 200)
	if len(list) != 1 || list[0].ID != id || !hash.MatchString(list[0].Token) {
		t.Fatal(list)
	}
	in.Action = archiveMove
	in.Token = list[0].Token
	return in
}

func storedItem(t *testing.T, h *server) archiveItem {
	t.Helper()
	items := archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)
	if len(items) != 1 {
		t.Fatal(items)
	}
	return items[0]
}

func TestArchiveFolderKeepsCommentsAndRetiresGuest(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	guest := login(t, h, "b", otherToken)
	body := op(1, folder(1), underFolder(document(10, 0, line(20, 0, "본문"))))
	expect(t, call(h, "POST", changes, body), 200)
	first := reviewedArchive(t, h, uid(101))
	expect(t, call(h, "POST", commentsPath, singleRowQuestion(80, 10, 20, "본문", "검토")), 200)
	archiveCall(t, h, testToken, first, 409)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
	alias := spaces + "/" + guestWorkspace(t, h, otherToken).ID
	path := prefix + "/publications/" + uid(10)
	webManagement(t, h, path, webCreate(webManagement(t, h, path+"?preview=1", "").Current.Source))
	folderPreview := archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws, ID: uid(101)}, 200)[0]
	if !folderPreview.ImpactKnown || folderPreview.Direct != 1 || folderPreview.Published != 1 || folderPreview.External != 0 {
		t.Fatal(folderPreview)
	}
	workspacePreview := archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws}, 200)[0]
	if !workspacePreview.ImpactKnown || workspacePreview.Direct != 0 || workspacePreview.Published != 1 || workspacePreview.Shared != 1 {
		t.Fatal(workspacePreview)
	}
	in := reviewedArchive(t, h, uid(101))
	archiveCall(t, h, otherToken, in, 404)
	archiveCall(t, h, testToken, in, 200)
	archiveCall(t, h, testToken, in, 404)
	expect(t, requestAs(h, otherToken, "GET", alias+"/entries", ""), 404)
	searchResult(t, h, testToken, searchPath, "검토", "본문", uid(101))
	item := storedItem(t, h)
	if item.Kind != "folder" || item.Count != 2 || !strings.Contains(item.Detail, "직접 공유 1건") || !strings.Contains(item.Detail, "링크 1개") {
		t.Fatal(item)
	}
	if len(archiveCall(t, h, otherToken, archiveRequest{Action: archiveList}, 200)) != 0 {
		t.Fatal("guest saw archive")
	}
	expect(t, call(h, "POST", changes, op(2, folder(1))), 409)
	h = serve(t, root)
	if got := storedItem(t, h); got != item {
		t.Fatal(got, item)
	}
	in.Action = archiveRestore
	in.Token = item.Token
	archiveCall(t, h, testToken, in, 200)
	archiveCall(t, h, testToken, in, 404)
	if len(archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)) != 0 {
		t.Fatal("restored archive still listed")
	}
	expect(t, requestAs(h, otherToken, "GET", alias+"/entries", ""), 404)
	got := searchResult(t, h, testToken, searchPath)
	if len(got.Comments) != 1 || len(got.Rows) != 1 || len(got.Entries) != 2 {
		t.Fatal(got)
	}
	stream := events(t, h, 0).Events
	if len(stream) != 3 || !strings.Contains(stream[1].Payload, `"archived":true`) || strings.Count(stream[1].Payload, `"kind":"removed"`) != 2 {
		t.Fatal(stream)
	}
	restored, err := parse([]byte(stream[2].Payload), ws)
	if err != nil || len(restored.Changes) != 2 || restored.Changes[1].Base != nil || restored.Changes[1].Rows[0].ID != uid(20) {
		t.Fatal(err, restored)
	}
}

func TestArchiveStalePreviewAndRestoreConflict(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(document(10, 0, line(20, 0, "원본"))))), 200)
	old := reviewedArchive(t, h, uid(101))
	expect(t, call(h, "POST", changes, op(2, underFolder(document(10, 1, line(20, 0, "다른 본문"))))), 200)
	archiveCall(t, h, testToken, old, 409)
	in := reviewedArchive(t, h, uid(10))
	archiveCall(t, h, testToken, in, 200)
	item := storedItem(t, h)
	if item.Parent != uid(101) {
		t.Fatal(item)
	}
	replacement := strings.Replace(document(11, 0, line(21, 0, "다른 문서")), "문서 11", "문서 10", 1)
	expect(t, call(h, "POST", changes, op(3, underFolder(replacement), folder(2))), 200)
	in.Action = archiveRestore
	in.Token = item.Token
	archiveCall(t, h, testToken, in, 409)
	in.Parent = "없는 컬렉션"
	archiveCall(t, h, testToken, in, 409)
	if got := storedItem(t, h); got != item {
		t.Fatal("archive lost on conflict", got)
	}
	in.Parent = "새 폴더 2"
	in.Name = "복원한 문서"
	archiveCall(t, h, testToken, in, 200)
	data := expect(t, call(h, "GET", prefix+"/entries", ""), 200)
	if !strings.Contains(data, "복원한 문서") {
		t.Fatal(data)
	}
}

func TestArchivePurgeRetainsTombstones(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "원본")))), 200)
	in := reviewedArchive(t, h, uid(10))
	archiveCall(t, h, testToken, in, 200)
	in.Action = archivePurge
	in.Token = storedItem(t, h).Token
	archiveCall(t, h, testToken, in, 200)
	archiveCall(t, h, testToken, in, 404)
	in.Action = archiveRestore
	archiveCall(t, h, testToken, in, 404)
	expect(t, call(h, "POST", changes, op(2, document(10, 0, line(23, 0, "재사용")))), 409)
	if len(events(t, h, 0).Events) != 2 {
		t.Fatal("purge or retry duplicated events")
	}
}

func TestArchiveReferenceAndRollback(t *testing.T) {
	h := serve(t, t.TempDir())
	row := fmt.Sprintf(`{"id":%q,"rank":"8","content":[{"type":"link","file_id":%q}]}`, uid(23), uid(10))
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "문서")), document(11, 0, row))), 200)
	archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws, ID: uid(10)}, 409)
	in := reviewedArchive(t, h, uid(11))
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, "CREATE TRIGGER fail_archive BEFORE DELETE ON entries BEGIN SELECT RAISE(IGNORE); END;")
	archiveCall(t, h, testToken, in, 409)
	if len(events(t, h, 0).Events) != 1 || len(archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)) != 0 {
		t.Fatal("partial archive")
	}
}

func TestArchiveDocumentWithGuestDraft(t *testing.T) {
	h := serve(t, t.TempDir())
	guest := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "본문")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
	alias := spaces + "/" + guestWorkspace(t, h, otherToken).ID
	in := reviewedArchive(t, h, uid(10))
	path := alias + "/private-tabs/" + uid(90)
	expect(t, requestAs(h, otherToken, "POST", path, tabChange(70, 0, "write", "개인 초안")), 200)
	archiveCall(t, h, testToken, in, 409)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 200)
	expect(t, requestAs(h, otherToken, "POST", path, tabChange(70, 1, "close", "")), 200)
	archiveCall(t, h, testToken, in, 200)
	expect(t, requestAs(h, otherToken, "GET", alias+"/entries", ""), 404)
}

func TestArchiveMissingLinkKeepsLabelAndAttachment(t *testing.T) {
	h := serve(t, t.TempDir())
	const data = "고정 원본"
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum(data), data), 204)
	first := document(10, 0, line(20, 0, "대상"))
	second := document(11, 0, imageLine(21, data, 10))
	expect(t, call(h, "POST", changes, withFiles(op(1, first, second), data)), 200)
	in := reviewedArchive(t, h, uid(11))
	archiveCall(t, h, testToken, in, 200)
	in.Action = archiveRestore
	in.Token = storedItem(t, h).Token
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(10)), 200)
	for _, item := range archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200) {
		if item.ID != uid(10) {
			continue
		}
		archiveCall(t, h, testToken, archiveRequest{Action: archivePurge, Workspace: ws, ID: item.ID, Token: item.Token}, 200)
	}
	archiveCall(t, h, testToken, in, 200)
	stream := events(t, h, 3).Events
	if len(stream) != 1 || !strings.Contains(stream[0].Payload, checksum(data)) || !strings.Contains(stream[0].Payload, "참조") || strings.Contains(stream[0].Payload, "file_id") {
		t.Fatal(stream)
	}
}

func TestArchiveMembershipAndCommentBoundary(t *testing.T) {
	h, a, b := commentFixture(t, t.TempDir())
	expect(t, call(h, "POST", commentsPath, question(b.UserID)), 200)
	sqlExec(t, fixtureDB(t, h), "UPDATE memberships SET role='member' WHERE user_id=? AND organization_id=?", b.UserID, a.PersonalOrganizationID)
	in := archiveRequest{Action: archivePreview, Workspace: ws, ID: uid(10)}
	item := archiveCall(t, h, otherToken, in, 200)[0]
	in.Token = item.Token
	in.Action = archiveMove
	archiveCall(t, h, testToken, in, 409)
	archiveCall(t, h, otherToken, in, 200)
	expect(t, call(h, "POST", commentsPath, response(31, `"body":"늦은 답글"`)), 409)
	if rows := archiveCall(t, h, otherToken, archiveRequest{Action: archiveList}, 200); len(rows) != 0 {
		t.Fatal(rows)
	}
	in.Token = storedItem(t, h).Token
	in.Action = archivePurge
	archiveCall(t, h, otherToken, in, 403)
	in.Action = archiveRestore
	archiveCall(t, h, otherToken, in, 403)
	archiveCall(t, h, testToken, in, 200)
	expect(t, call(h, "POST", commentsPath, response(31, `"body":"새 답글"`)), 200)
}
