package main

import (
	"encoding/json/v2"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func TestArchiveLinkedTargetRequiresRestoreFirst(t *testing.T) {
	h := serve(t, t.TempDir())
	link := fmt.Sprintf(`{"id":%q,"rank":"8","content":[{"type":"link","file_id":%q,"name":"대상"}]}`, uid(23), uid(10))
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(document(10, 0, line(20, 0, "문서"))), document(11, 0, link))), 200)
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(11)), 200)
	a := archiveRequest{Action: archiveRestore, Workspace: ws, ID: uid(11), Token: storedItem(t, h).Token}
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(101)), 200)
	raw, err := json.Marshal(a)
	if err != nil {
		t.Fatal(err)
	}
	if got := expect(t, call(h, "POST", archivePath, string(raw)), 409); !strings.Contains(got, "archive-link-pending") {
		t.Fatal(got)
	}
	if got := events(t, h, 3).Events; len(got) != 0 {
		t.Fatal("failed restore wrote history", got)
	}
	for _, item := range archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200) {
		if item.ID == uid(101) {
			archiveCall(t, h, testToken, archiveRequest{Action: archiveRestore, Workspace: ws, ID: item.ID, Token: item.Token}, 200)
		}
	}
	archiveCall(t, h, testToken, a, 200)
	if stream := events(t, h, 4).Events; len(stream) != 1 || !strings.Contains(stream[0].Payload, `"file_id":"`+uid(10)+`"`) {
		t.Fatal(stream)
	}
}

func TestArchiveQuotaMatchesReconstruction(t *testing.T) {
	h := serve(t, t.TempDir())
	org := login(t, h, "a", testToken).PersonalOrganizationID
	guest := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(document(10, 0, line(20, 0, "보관"))))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
	path := prefix + "/publications/" + uid(10)
	webManagement(t, h, path, webCreate(webManagement(t, h, path+"?preview=1", "").Current.Source))
	check := func() {
		t.Helper()
		total, err := h.countBytes(t.Context(), org)
		if err != nil {
			t.Fatal(err)
		}
		if got := h.quota.usage[org].used; got != total {
			t.Fatalf("recorded=%d measured=%d", got, total)
		}
	}
	check()
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(101)), 200)
	check()
	archiveCall(t, h, testToken, archiveRequest{Action: archiveRestore, Workspace: ws, ID: uid(101), Token: storedItem(t, h).Token}, 200)
	check()
}

func TestArchivePurgeReleasesWorkspaceSlotAndQuota(t *testing.T) {
	h := serve(t, t.TempDir())
	p := login(t, h, "a", testToken)
	org := p.PersonalOrganizationID
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(seed, other)), 200)
	expect(t, call(h, "PATCH", moveToOther, `{"revision":0,"deleted":true}`), 200)
	sqlExec(t, fixtureDB(t, h), `WITH RECURSIVE batch(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM batch WHERE n<?)
 INSERT INTO workspaces SELECT printf('B0000000-0000-4000-8000-%012d',n),?,'등록',?,printf('req%d',n) FROM batch`, catalog.MaxSpaces-2, org, p.UserID)
	request := catalog.Registration{OrganizationID: org, RequestID: uid(456), Name: "새 공간"}
	if _, err := h.catalog.Register(t.Context(), p.UserID, request); !errors.Is(err, catalog.ErrLimit) {
		t.Fatal(err)
	}
	archiveCall(t, h, testToken, archiveRequest{Action: archivePurge, Workspace: other, Token: storedItem(t, h).Token}, 200)
	id, err := h.catalog.Register(t.Context(), p.UserID, request)
	if err != nil {
		t.Fatal(err)
	}
	spaces, err := h.catalog.WorkspaceProjections(t.Context(), org)
	if err != nil || len(spaces) != catalog.MaxSpaces || spaces[id] == "" || spaces[ws] == "" {
		t.Fatal(err, len(spaces))
	}
	if _, ok := spaces[other]; ok {
		t.Fatal("purged ID charged")
	}
	expect(t, call(h, "POST", changes, op(2, folder(21))), 200)
	total, err := h.countBytes(t.Context(), org)
	if err != nil || total != h.quota.usage[org].used {
		t.Fatal(err, total, h.quota.usage[org].used)
	}
}

func TestArchiveNewParentAndTopLevel(t *testing.T) {
	h := serve(t, t.TempDir())
	longName := strings.Repeat("기록", 50)
	expect(t, call(h, "POST", changes, op(1, folder(1), strings.Replace(folder(2), "새 폴더 2", longName, 1), underFolder(document(10, 0, line(20, 0, "보관"))))), 200)
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(10)), 200)
	archiveCall(t, h, testToken, archiveRequest{Action: archiveRestore, Workspace: ws, ID: uid(10), Parent: "/", Token: storedItem(t, h).Token}, 200)
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(101)), 200)
	archiveCall(t, h, testToken, archiveRequest{Action: archiveRestore, Workspace: ws, ID: uid(101), Parent: longName, Token: storedItem(t, h).Token}, 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var n int
	err = db.QueryRow("SELECT count(*) FROM entries WHERE (id=? AND parent IS NULL) OR (id=? AND parent=?)", uid(10), uid(101), uid(102)).Scan(&n)
	if err != nil || n != 2 {
		t.Fatal(n, err)
	}
}

func TestArchivePreviewNamesAndSeparateRoots(t *testing.T) {
	h := serve(t, t.TempDir())
	initial := []string{folder(1)}
	for i := 10; i < 14; i++ {
		initial = append(initial, underFolder(document(i, 0, line(i+10, 0, "내용"))))
	}
	expect(t, call(h, "POST", changes, op(1, initial...)), 200)
	check := func(id string) {
		t.Helper()
		detail := archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws, ID: id}, 200)[0].Detail
		if !strings.Contains(detail, "문서 10, 문서 11, 문서 12 외 1개") || strings.Contains(detail, "문서 13") {
			t.Fatal(detail)
		}
	}
	check(uid(101))
	for i := 10; i < 14; i++ {
		archiveCall(t, h, testToken, reviewedArchive(t, h, uid(i)), 200)
	}
	check("")
}

func TestArchiveSummaryBeyondListLimits(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, archiveSchema)
	sqlExec(t, db, `WITH RECURSIVE roots(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM roots WHERE n<=?)
 INSERT INTO archive_roots SELECT printf('B0000000-0000-4000-8000-%012d',n),'document',printf('문서 %d',n),'',1,
 printf('%0128d',n),printf('%064x',n),x'00' FROM roots`, maxEntries)
	request := archiveRequest{Action: archivePreview, Workspace: ws}
	before := archiveCall(t, h, testToken, request, 200)[0]
	if before.Count-before.RestoreCount != maxEntries+1 || !strings.Contains(before.Detail, "문서 1, 문서 2, 문서 3 외") {
		t.Fatal(before)
	}
	sqlExec(t, db, "UPDATE archive_roots SET digest=? WHERE rowid=?", checksum("another version"), maxEntries)
	after := archiveCall(t, h, testToken, request, 200)[0]
	if before.Detail != after.Detail || before.Token == after.Token {
		t.Fatal(before, after)
	}
}

func TestArchiveRestoreAudience(t *testing.T) {
	for _, tc := range []struct {
		name   string
		id     string
		member bool
	}{
		{"workspace grant before document restore", uid(10), false},
		{"organization member before folder restore", uid(101), true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h := serve(t, t.TempDir())
			a := login(t, h, "a", testToken)
			b := login(t, h, "b", otherToken)
			c := login(t, h, "c", thirdToken)
			body := op(1, folder(1), underFolder(document(10, 0, line(20, 0, "본문"))), document(11, 0, line(21, 0, "다른 문서")))
			expect(t, call(h, "POST", changes, body), 200)
			archiveCall(t, h, testToken, reviewedArchive(t, h, tc.id), 200)
			in := archiveRequest{Action: archiveRestore, Workspace: ws, ID: tc.id, Token: storedItem(t, h).Token}
			if tc.member {
				sqlExec(t, fixtureDB(t, h), "INSERT INTO memberships VALUES(?,?,'member')", b.UserID, a.PersonalOrganizationID)
			} else {
				expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "viewer")), 200)
			}
			archiveCall(t, h, testToken, in, 409)
			changed := storedItem(t, h)
			if !changed.ImpactKnown || changed.Team != tc.member || (changed.External == 1) == tc.member {
				t.Fatal(changed)
			}
			in.Token = changed.Token
			expect(t, call(h, "PUT", documentCollaborators(11), shareRequest(c.Email, "viewer")), 200)
			archiveCall(t, h, testToken, in, 200)
		})
	}
}

func TestArchiveImpactAndOriginalPath(t *testing.T) {
	h := serve(t, t.TempDir())
	guest := login(t, h, "b", otherToken)
	doc := strings.Replace(underFolder(document(10, 0, line(20, 0, "본문"))), uid(101), uid(102), 1)
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(folder(2)), doc)), 200)
	query := archiveRequest{Action: archivePreview, Workspace: ws, ID: uid(10)}
	before := archiveCall(t, h, testToken, query, 200)[0]
	if !before.ImpactKnown || before.Direct != 0 || before.Published != 0 || before.External != 0 ||
		before.Team || !strings.HasSuffix(before.Path, " › 새 폴더 1 › 새 폴더 2") {
		t.Fatal(before)
	}
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(guest.Email, "viewer")), 200)
	after := archiveCall(t, h, testToken, query, 200)[0]
	if after.External != 1 || after.Token == before.Token {
		t.Fatal(after)
	}
	query.Action = archiveMove
	query.Token = before.Token
	archiveCall(t, h, testToken, query, 409)
	query.Token = after.Token
	archiveCall(t, h, testToken, query, 200)
	item := storedItem(t, h)
	if !item.ImpactKnown || item.External != 1 || item.Path != before.Path {
		t.Fatal(item)
	}
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, "DROP TRIGGER remove_archive_path; DROP TABLE archive_paths")
	legacy := storedItem(t, h)
	if legacy.External != 1 || legacy.Token != item.Token || !strings.HasSuffix(legacy.Path, " › …") {
		t.Fatal(legacy)
	}
	query.Action = archiveRestore
	query.Token = legacy.Token
	archiveCall(t, h, testToken, query, 200)
}
