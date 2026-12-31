package main

import (
	"encoding/json/v2"
	"path/filepath"
	"strings"
	"testing"
)

func readArchivePage(t *testing.T, h *server, token string, query archiveRequest) archiveResponse {
	t.Helper()
	data, err := json.Marshal(query)
	if err != nil {
		t.Fatal(err)
	}
	raw := expect(t, requestAs(h, token, "POST", archivePath, string(data)), 200)
	if len(raw) >= 2<<20 {
		t.Fatalf("oversized response: %d", len(raw))
	}
	var page archiveResponse
	if err = json.Unmarshal([]byte(raw), &page, json.RejectUnknownMembers(true)); err != nil || page.Items == nil {
		t.Fatal(err)
	}
	if page.Next == "" && strings.Contains(raw, `"next":`) {
		t.Fatal("last page should omit cursor")
	}
	return page
}

func TestArchivePageBoundaries(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, archiveSchema)
	const count = 6500
	// The names and details alone exceed the previous aggregate eight MiB cap.
	detail := strings.Repeat("기록 \"\\", 150)
	_, err = db.Exec(`WITH RECURSIVE roots(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM roots WHERE n<?)
 INSERT INTO archive_roots SELECT printf('A0000000-0000-4000-8000-%012d',n),'document','문서','',1,?,'digest',x'00' FROM roots`, count, detail)
	if err != nil {
		t.Fatal(err)
	}
	query := archiveRequest{Action: archiveList}
	first := ""
	total := 0
	for {
		page := readArchivePage(t, h, testToken, query)
		if len(page.Items) == 0 {
			t.Fatal("empty page")
		}
		for _, item := range page.Items {
			total++
			if item.ID != uid(total) || !strings.HasSuffix(item.Detail, detail) || !strings.HasPrefix(item.Detail, "보관 번호 #") || total > count {
				t.Fatalf("unexpected record %d: %s", total, item.ID)
			}
		}
		if page.Next == "" {
			break
		}
		if first == "" {
			first = page.Next
		}
		query.After = page.Next
	}
	if total != count || first == "" {
		t.Fatal(total, first)
	}
	archiveCall(t, h, testToken, archiveRequest{Action: archivePrivate, After: first}, 409)
	archiveCall(t, h, testToken, archiveRequest{Action: archiveList, After: "bogus"}, 400)
	archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws, After: first}, 400)
	sqlExec(t, db, "UPDATE archive_roots SET name='바뀐 제목' WHERE rowid=6500")
	archiveCall(t, h, testToken, archiveRequest{Action: archiveList, After: first}, 409)
}

func TestArchivePrivateListing(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", defaultPath, ""), 200)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "viewer")), 200)
	path := tabsPath + "/" + uid(12)
	put := func(token, name string) {
		data := `{"archived":"` + uid(99) + `","name":"` + name + `","rows":["비공개 본문"],"comments":["비공개 댓글"]}`
		expect(t, requestAs(h, token, "POST", path, tabChange(70, 0, "write", data)), 200)
	}
	put(testToken, "나")
	put(otherToken, "다른 사용자")
	expect(t, call(h, "POST", tabsPath+"/"+uid(13), tabChange(70, 0, "write", `{"name":"활성"}`)), 200)
	expect(t, call(h, "POST", tabsPath+"/"+uid(14), tabChange(70, 0, "write", "legacy")), 200)
	query := archiveRequest{Action: archivePrivate}
	for token, name := range map[string]string{testToken: "나", otherToken: "다른 사용자"} {
		page := readArchivePage(t, h, token, query)
		if len(page.Items) != 1 || page.Next != "" {
			t.Fatal(page)
		}
		item := page.Items[0]
		if item.Name != name || item.ID != uid(12) || item.Workspace != ws || item.Org == "" || item.Kind != "document" ||
			item.Token != uid(99) || item.Detail != "자료" || item.Count != 1 || item.Parent != "" {
			t.Fatal(item)
		}
	}
	if len(archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)) != 0 {
		t.Fatal("private item in shared archive")
	}
	expect(t, call(h, "DELETE", collaboratorsPath+"/"+b.UserID, ""), 200)
	if len(archiveCall(t, h, otherToken, query, 200)) != 0 {
		t.Fatal("revoked user saw private item")
	}
	expect(t, call(h, "PATCH", prefix, `{"revision":0,"deleted":true}`), 200)
	if len(archiveCall(t, h, testToken, query, 200)) != 0 {
		t.Fatal("private item in archived workspace")
	}
}

func TestArchiveRetiredPages(t *testing.T) {
	h := serve(t, t.TempDir())
	db := fixtureDB(t, h)
	owner := login(t, h, "a", testToken)
	const count = 16000
	sqlExec(t, db, `WITH RECURSIVE batch(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM batch WHERE n<?)
 INSERT INTO workspaces SELECT printf('A0000000-0000-4000-8000-%012d',n),?,'퇴역',?,printf('retired%d',n) FROM batch`, count, owner.PersonalOrganizationID, owner.UserID)
	sqlExec(t, db, `INSERT INTO purged_workspaces SELECT id FROM workspaces WHERE request_id LIKE 'retired%'`)
	q := archiveRequest{Action: archiveRetired}
	total := 0
	for {
		page := readArchivePage(t, h, testToken, q)
		for _, item := range page.Items {
			total++
			if item != (archiveItem{Workspace: uid(total)}) || total > count {
				t.Fatalf("unexpected retired record %d: %+v", total, item)
			}
		}
		if page.Next == "" {
			break
		}
		q.After = page.Next
	}
	if q.After == "" || total != count {
		t.Fatal(total, q.After)
	}
}
