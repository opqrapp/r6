package main

import (
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func singleRowQuestion(id, document, row int, quote, body string) string {
	return fmt.Sprintf(`{"id":%q,"threadID":%q,"documentID":%q,
		"anchor":{"segments":[{"rowID":%q,"start":0,"quote":%q}]},"body":%q}`,
		uid(id), uid(id), uid(document), uid(row), quote, body)
}

func TestCommentSharingScopes(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	initial := op(1, document(10, 0, line(20, 0, "👩‍💻문장")+","+line(21, 1, "예시입니다.")),
		document(11, 0, line(22, 0, "다른 문서")))
	expect(t, call(h, "POST", changes, initial), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	expect(t, call(h, "PUT", documentCollaborators(11), shareRequest(c.Email, "editor")), 200)
	alias := spaces + "/" + guestWorkspace(t, h, otherToken).ID
	comments := alias + "/comments"
	if list := sharingRoster(t, call(h, "GET", membersPath, "")); len(list) != 1 || list[0].UserID != a.UserID {
		t.Fatalf("document grants leaked into workspace membership: %+v", list)
	}
	for _, roster := range []*httptest.ResponseRecorder{
		call(h, "GET", membersPath+"?document="+uid(10), ""),
		requestAs(h, otherToken, "GET", alias+"/members", ""),
		requestAs(h, otherToken, "GET", alias+"/members?document="+uid(10), ""),
	} {
		list := sharingRoster(t, roster)
		if len(list) != 2 || list[0].UserID != a.UserID || list[1].UserID != b.UserID {
			t.Fatalf("wrong mention list: %+v", list)
		}
	}
	for _, query := range []string{"?document=", "?other=1", "?document=" + uid(10) + "&document=" + uid(11)} {
		expect(t, call(h, "GET", membersPath+query, ""), 400)
	}
	expect(t, requestAs(h, otherToken, "GET", alias+"/members?document="+uid(11), ""), 404)
	expect(t, requestAs(h, otherToken, "GET", commentsPath, ""), 404)
	expect(t, requestAs(h, thirdToken, "GET", comments, ""), 404)
	private := singleRowQuestion(41, 11, 22, "다른 문서", "비공개")
	expect(t, requestAs(h, otherToken, "POST", comments, private), 409)
	expect(t, call(h, "POST", commentsPath, private), 200)
	expect(t, requestAs(h, otherToken, "POST", comments, question(c.UserID)), 409)
	expect(t, call(h, "POST", commentsPath, question(c.UserID)), 409)
	expect(t, call(h, "POST", commentsPath, question(b.UserID)), 200)
	reply := response(31, `"body":"답글"`)
	for range 2 {
		if raw := expect(t, requestAs(h, otherToken, "POST", comments, reply), 200); raw != `{"seq":2}` {
			t.Fatal("document receipt leaked source sequence", raw)
		}
	}
	guest := commentPageAt(t, h, otherToken, comments, 0)
	if len(guest.Events) != 2 || guest.Events[0].ID != uid(30) || guest.Events[1].AuthorID != b.UserID ||
		len(commentPage(t, h, testToken, 0).Events) != 3 {
		t.Fatal("source and document comment streams mixed")
	}
	expect(t, requestAs(h, otherToken, "GET", comments+"?after=3", ""), 409)
	finish := pendingUpload(t, h, otherToken, "POST", comments, response(32, `"body":"권한 변경 중"`))
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	finish(403)
	expect(t, requestAs(h, otherToken, "POST", comments, reply), 403)
	expect(t, requestAs(h, otherToken, "GET", comments, ""), 200)
	poll := make(chan *httptest.ResponseRecorder, 1)
	go func() { poll <- requestAs(h, otherToken, "GET", comments+"?after=2&wait=20", "") }()
	waitForSubscriber(t, h, filepath.Join(h.root, ws, "documents", uid(10), "comments"))
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	select {
	case got := <-poll:
		expect(t, got, 404)
	case <-time.After(3 * time.Second):
		t.Fatal("revocation did not cancel the document comment poll")
	}
	expect(t, requestAs(h, otherToken, "GET", alias+"/members", ""), 404)
}

func TestCommentInvitationSnapshot(t *testing.T) {
	root := t.TempDir()
	h, _, b := commentFixture(t, root)
	c := login(t, h, "c", thirdToken)
	post := func(body string) { t.Helper(); expect(t, call(h, "POST", commentsPath, body), 200) }
	post(question(b.UserID))
	post(commentEdit(31, 30, `"body":"초대 당시 공개"`))
	post(response(32, `"body":"지운 답글"`))
	post(commentEdit(33, 32, `"deleted":true`))
	post(response(34, `"resolved":true`))
	post(singleRowQuestion(40, 10, 20, "👩‍💻문장", "지운 원글"))
	post(strings.ReplaceAll(response(41, `"body":"남은 답글"`), uid(30), uid(40)))
	post(strings.ReplaceAll(commentEdit(42, 40, `"deleted":true`), uid(30), uid(40)))
	post(singleRowQuestion(50, 10, 20, "문장", "지운 대화"))
	post(strings.ReplaceAll(commentEdit(51, 50, `"deleted":true`), uid(30), uid(50)))
	post(singleRowQuestion(60, 11, 22, "다른 문서", "다른 문서의 댓글"))
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "문장")))), 200)
	invite := func() string {
		t.Helper()
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "editor")), 200)
		return spaces + "/" + guestWorkspace(t, h, thirdToken).ID
	}
	alias := invite()
	h = serve(t, root)
	raw := expect(t, requestAs(h, thirdToken, "GET", alias+"/comments", ""), 200)
	for _, private := range []string{"👩‍💻", "입니다.", "이 부분 확인", "지운", "다른 문서", b.UserID, uid(50)} {
		if strings.Contains(raw, private) {
			t.Fatalf("snapshot exposed %q: %s", private, raw)
		}
	}
	page := commentPageAt(t, h, thirdToken, alias+"/comments", 0)
	if len(page.Events) != 5 || page.Events[0].Body != "초대 당시 공개" ||
		page.Events[0].Anchor.Segments[0].Quote != "문장" || page.Events[1].Resolved == nil || !*page.Events[1].Resolved ||
		page.Events[2].Body != "삭제된 댓글" || page.Events[2].Anchor.Segments[0].RowID != uid(40) ||
		page.Events[3].Body != "남은 답글" || page.Events[4].Deleted == nil || !*page.Events[4].Deleted {
		t.Fatal("unexpected initial discussion", raw)
	}
	post(response(61, `"resolved":false`))
	reply := response(62, `"body":"답변했습니다"`)
	if got := expect(t, requestAs(h, thirdToken, "POST", alias+"/comments", reply), 200); got != `{"seq":7}` {
		t.Fatal("wrong cursor after snapshot", got)
	}
	expect(t, requestAs(h, thirdToken, "DELETE", alias+"/collaborators/"+c.UserID, ""), 204)
	post(commentEdit(63, 30, `"body":"재초대 시점"`))
	again := invite()
	expect(t, requestAs(h, thirdToken, "GET", alias+"/comments", ""), 404)
	raw = expect(t, requestAs(h, thirdToken, "GET", again+"/comments", ""), 200)
	if strings.Contains(raw, "초대 당시 공개") || !strings.Contains(raw, "재초대 시점") {
		t.Fatal("fresh invitation reused a private revision", raw)
	}
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(c.Email, "viewer")), 200)
	expect(t, requestAs(h, thirdToken, "GET", again+"/comments", ""), 404)
	raw = expect(t, requestAs(h, thirdToken, "GET", commentsPath, ""), 200)
	if !strings.Contains(raw, "다른 문서의 댓글") || !strings.Contains(raw, "지운 답글") {
		t.Fatal("workspace grant did not retain full history", raw)
	}
	expect(t, requestAs(h, thirdToken, "POST", commentsPath, reply), 403)
}
