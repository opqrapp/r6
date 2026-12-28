package main

import (
	"encoding/json/v2"
	"fmt"
	"reflect"
	"strings"
	"testing"
)

const searchPath = prefix + "/search-text"

func searchResult(t *testing.T, h *server, token, path string, private ...string) searchPage {
	t.Helper()
	raw := expect(t, requestAs(h, token, "GET", path, ""), 200)
	var page searchPage
	if err := json.Unmarshal([]byte(raw), &page, json.RejectUnknownMembers(true)); err != nil ||
		page.Entries == nil || page.Rows == nil || page.Comments == nil {
		t.Fatalf("bad search page %v %.500s", err, raw)
	}
	for _, word := range private {
		if strings.Contains(raw, word) {
			t.Fatalf("unexpected %q in search response", word)
		}
	}
	return page
}

func TestSearchTextDocumentBoundary(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	expect(t, call(h, "GET", searchPath, ""), 404)
	const data = "original file bytes"
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum(data), data), 204)
	file := fmt.Sprintf(`{"id":%q,"kind":"file","name":"비공개 파일","asset":%q,"rows":[],"removed":[]}`, uid(40), checksum(data))
	initial := op(1, folder(1), file, underFolder(document(10, 0, line(20, 0, "지난 버전"))),
		document(11, 0, line(21, 0, "비공개 문서")))
	expect(t, call(h, "POST", changes, withFiles(initial, data)), 200)
	row := strings.Replace(imageLine(20, data, 40), `"width":100`, `"width":100,"name":"사진","caption":"새해"`, 1)
	row = strings.Replace(row, `"content":[`, `"content":[{"type":"style","style":11,"language":"swift"},{"type":"text","text":"한글\n코드","name":"비공개 이름","caption":"비공개 설명"},`, 1)
	edited := op(2, underFolder(document(10, 1, row)))
	expect(t, call(h, "POST", changes, withFiles(edited, data)), 200)

	expect(t, requestAs(h, "", "GET", searchPath, ""), 401)
	expect(t, requestAs(h, otherToken, "GET", searchPath, ""), 404)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest("c@example.invalid", "viewer")), 200)
	all := searchResult(t, h, thirdToken, searchPath, "지난 버전", checksum(data), data)
	if all.Workspace != ws || all.Seq != 2 || all.CommentSeq != 0 || len(all.Entries) != 4 ||
		all.Entries[0].Parent == nil || *all.Entries[0].Parent != uid(101) || len(all.Rows) != 2 {
		t.Fatal(all)
	}
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	alias := guestWorkspace(t, h, otherToken).ID
	path := spaces + "/" + alias + "/search-text"
	page := searchResult(t, h, otherToken, path, ws, uid(101), uid(40), uid(11), "비공개", "지난 버전",
		"swift", "width", "rank", "asset_id", "file_id", checksum(data), data)
	if page.Workspace != alias || page.Seq != 1 || page.CommentSeq != 0 || len(page.Entries) != 1 ||
		page.Entries[0].Parent != nil || len(page.Rows) != 1 || page.Rows[0].DocumentID != uid(10) || page.Rows[0].ID != uid(20) {
		t.Fatal(page)
	}
	parts, err := json.Marshal(page.Rows[0].Content)
	if err != nil || string(parts) != `[{"type":"text","text":"한글\n코드"},{"type":"image","name":"사진","caption":"새해"},{"type":"link","name":"참조"}]` {
		t.Fatal(string(parts), err)
	}
	expect(t, requestAs(h, otherToken, "GET", searchPath, ""), 404)
	expect(t, requestAs(h, thirdToken, "GET", path, ""), 404)
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	expect(t, requestAs(h, otherToken, "GET", path+"?seq=1&commentSeq=0", ""), 404)
}

func TestSearchTextOutlineOrder(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	child := func(id, position int) string {
		return strings.Replace(line(id, position, "하위 행"), `"position"`, fmt.Sprintf(`"parent":%q,"position"`, uid(90)), 1)
	}
	outline := strings.Join([]string{line(90, 0, "첫 행"), child(80, 0), child(70, 1), line(60, 1, "다음 행")}, ",")
	initial := op(1, document(10, 0, outline), document(11, 0, line(50, 0, "다른 문서")))
	expect(t, call(h, "POST", changes, initial), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	path := spaces + "/" + guestWorkspace(t, h, otherToken).ID + "/search-text"
	page := searchResult(t, h, otherToken, path, "rank", "position", uid(50), uid(11))
	rows := page.Rows
	if len(rows) != 4 || rows[0].ID != uid(60) || rows[1].ID != uid(70) || rows[2].ID != uid(80) || rows[3].ID != uid(90) {
		t.Fatal("pagination order must stay by ID", rows)
	}
	if rows[0].Parent != nil || rows[0].Previous == nil || *rows[0].Previous != uid(90) ||
		rows[1].Parent == nil || *rows[1].Parent != uid(90) || rows[1].Previous == nil || *rows[1].Previous != uid(80) ||
		rows[2].Parent == nil || *rows[2].Parent != uid(90) || rows[2].Previous != nil ||
		rows[3].Parent != nil || rows[3].Previous != nil {
		t.Fatal("incorrect outline links", rows)
	}
}

func TestSearchTextCurrentComments(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	c := login(t, h, "c", thirdToken)
	post := func(body string) { t.Helper(); expect(t, call(h, "POST", commentsPath, body), 200) }
	post(question(b.UserID))
	post(commentEdit(31, 30, `"body":"초대 시점"`))
	post(response(32, `"body":"지운 답글"`))
	post(commentEdit(33, 32, `"deleted":true`))
	post(response(34, `"body":"남긴 답글"`))
	post(response(35, `"resolved":true`))
	post(singleRowQuestion(36, 11, 22, "다른 문서", "다른 문서의 댓글"))
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "viewer")), 200)
	path := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/search-text"
	before := searchResult(t, h, thirdToken, path, "지운 답글", "이 부분 확인", "다른 문서", "anchor", "mentions", b.UserID)
	if before.CommentSeq != 3 || len(before.Comments) != 2 || before.Comments[0].Body != "초대 시점" ||
		before.Comments[1].Body != "남긴 답글" || before.Comments[1].ThreadID != uid(30) {
		t.Fatal(before)
	}
	for _, comment := range before.Comments {
		if comment.RowID != uid(20) || comment.Start == nil || *comment.Start != 5 {
			t.Fatal("missing first UTF-16 position for comment or reply", comment)
		}
	}
	post(commentEdit(37, 30, `"body":"다시 수정"`))
	after := searchResult(t, h, thirdToken, path+"?seq=1&commentSeq=3", "초대 시점", "지운 답글", "다른 문서")
	if after.CommentSeq != 4 || len(after.Comments) != 2 || after.Comments[0].Body != "다시 수정" {
		t.Fatal(after)
	}
	post(commentEdit(38, 30, `"deleted":true`))
	post(commentEdit(39, 34, `"body":"마지막 답글"`))
	guest := searchResult(t, h, thirdToken, path, "초대 시점", "다시 수정", "남긴 답글", "다른 문서")
	if guest.CommentSeq != 6 || len(guest.Comments) != 1 || guest.Comments[0].ID != uid(34) ||
		guest.Comments[0].Body != "마지막 답글" || guest.Comments[0].DocumentID != uid(10) {
		t.Fatal(guest)
	}
	all := searchResult(t, h, testToken, searchPath, "이 부분 확인", "다시 수정", "지운 답글", "남긴 답글")
	if all.CommentSeq != 10 || len(all.Comments) != 2 || !reflect.DeepEqual(all.Comments[0], guest.Comments[0]) ||
		all.Comments[1].Body != "다른 문서의 댓글" {
		t.Fatal(all)
	}
	unchanged := searchResult(t, h, thirdToken, path+"?seq=1&commentSeq=6")
	if unchanged.Seq != 1 || unchanged.CommentSeq != 6 || unchanged.NextCursor != "" ||
		len(unchanged.Entries)+len(unchanged.Rows)+len(unchanged.Comments) != 0 {
		t.Fatal(unchanged)
	}
}

func TestSearchTextCommentPositions(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	c := login(t, h, "c", thirdToken)
	for _, post := range []string{
		question(b.UserID), response(31, `"body":"공개 답글"`),
		singleRowQuestion(40, 10, 20, "👩‍💻문장", "인용이 사라진 댓글"),
		strings.ReplaceAll(response(41, `"body":"같은 인용의 답글"`), uid(30), uid(40)),
	} {
		expect(t, call(h, "POST", commentsPath, post), 200)
	}
	// The first thread moves to offset zero. The second quote is private at invitation time.
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "문장")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "viewer")), 200)
	path := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/search-text"
	page := searchResult(t, h, thirdToken, path, "👩‍💻", "anchor", "quote", "prefix", "suffix")
	if len(page.Comments) != 4 {
		t.Fatal(page.Comments)
	}
	for i, comment := range page.Comments {
		if i < 2 {
			if comment.RowID != uid(20) || comment.Start == nil || *comment.Start != 0 {
				t.Fatal("invitation offset not used", comment)
			}
		} else if comment.RowID != "" || comment.Start != nil {
			t.Fatal("private quote location exposed", comment)
		}
	}
	expect(t, call(h, "POST", changes, op(3, document(10, 2, line(21, 0, "예시입니다."), 20))), 200)
	page = searchResult(t, h, thirdToken, path, uid(20), `"rowID"`, `"start"`)
	if len(page.Comments) != 4 {
		t.Fatal("comments disappeared with their original row", page.Comments)
	}
}

func TestSearchTextPages(t *testing.T) {
	h := serve(t, t.TempDir())
	var entries, lines []string
	for i := range searchPageSize {
		entries = append(entries, folder(i))
	}
	for i := range searchPageSize - 2 {
		lines = append(lines, line(2000+i, i, "내용"))
	}
	entries = append(entries, document(10, 0, strings.Join(lines, ",")))
	expect(t, call(h, "POST", changes, op(1, entries...)), 200)
	for i := range 3 {
		expect(t, call(h, "POST", commentsPath, singleRowQuestion(30+i, 10, 2000, "내용", "답변")), 200)
	}
	first := searchResult(t, h, testToken, searchPath)
	if len(first.Entries) != searchPageSize || first.NextCursor == "" || len(first.Rows)+len(first.Comments) != 0 {
		t.Fatal("wrong entry page")
	}
	next := searchPath + "?after=" + first.NextCursor
	second := searchResult(t, h, testToken, next)
	if len(second.Entries) != 1 || second.Entries[0].ID != uid(100+searchPageSize-1) ||
		len(second.Rows) != searchPageSize-2 || len(second.Comments) != 1 || second.NextCursor == "" {
		t.Fatal("wrong row page")
	}
	last := searchResult(t, h, testToken, searchPath+"?after="+second.NextCursor)
	if len(last.Rows)+len(last.Entries) != 0 || len(last.Comments) != 2 || last.Comments[0].ID != uid(31) ||
		last.Comments[1].ID != uid(32) || last.NextCursor != "" {
		t.Fatal("wrong comment page")
	}
	expect(t, call(h, "POST", commentsPath, commentEdit(33, 30, `"body":"바뀐 답변"`)), 200)
	expect(t, call(h, "GET", next, ""), 409)
	first = searchResult(t, h, testToken, searchPath)
	expect(t, call(h, "POST", changes, op(2, folder(searchPageSize))), 200)
	expect(t, call(h, "GET", searchPath+"?after="+first.NextCursor, ""), 409)
}

func TestSearchTextLargeRow(t *testing.T) {
	h := serve(t, t.TempDir())
	big := strings.Repeat("a", searchPageBytes)
	doc := document(10, 0, line(20, 1, big)+","+line(21, 0, "시작"))
	expect(t, call(h, "POST", changes, op(1, doc)), 200)
	entries := searchResult(t, h, testToken, searchPath)
	rows := searchResult(t, h, testToken, searchPath+"?after="+entries.NextCursor)
	if len(rows.Entries) != 0 || len(rows.Rows) != 1 || rows.Rows[0].ID != uid(20) ||
		rows.Rows[0].Content[0].Text == nil || *rows.Rows[0].Content[0].Text != big ||
		rows.Rows[0].Previous == nil || *rows.Rows[0].Previous != uid(21) {
		t.Fatal("large row was split or omitted")
	}
	last := searchResult(t, h, testToken, searchPath+"?after="+rows.NextCursor)
	if len(last.Rows) != 1 || last.Rows[0].ID != uid(21) || last.Rows[0].Previous != nil || last.NextCursor != "" {
		t.Fatal("large row cursor did not advance")
	}
}

func TestSearchTextRequest(t *testing.T) {
	h := serve(t, t.TempDir())
	defaultResult(t, call(h, "POST", defaultPath, ""))
	expect(t, call(h, "POST", changes, seed), 200)
	for _, q := range []string{
		"q=hidden", "after=", "seq=0", "commentSeq=0", "seq=01&commentSeq=1", "seq=0&commentSeq=-1",
		"seq=0&seq=0&commentSeq=0", "after=a&after=b", "after=1.0.other." + uid(3), "after=1.0.rows.bad",
		"after=1.0.rows." + uid(3) + "&seq=0&commentSeq=0", "after=" + strings.Repeat("a", 512),
	} {
		expect(t, call(h, "GET", searchPath+"?"+q, ""), 400)
	}
	expect(t, call(h, "PATCH", prefix, `{"deleted":true,"revision":0}`), 200)
	expect(t, call(h, "GET", searchPath, ""), 404)
}
