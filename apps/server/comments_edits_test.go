package main

import (
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
)

func commentEdit(op, target int, action string) string {
	return response(op, fmt.Sprintf(`"targetID":%q,%s`, uid(target), action))
}

func TestCommentEditsAndTombstones(t *testing.T) {
	root := t.TempDir()
	h, a, b := commentFixture(t, root)
	first := question(b.UserID)
	expect(t, call(h, "POST", commentsPath, first), 200)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, response(31, `"body":"답변"`)), 200)
	expect(t, call(h, "POST", commentsPath, response(32, `"resolved":true`)), 200)
	edit := commentEdit(33, 31, `"body":"답변 보완","mentions":["`+a.UserID+`"]`)
	deletion := commentEdit(34, 30, `"deleted":true`)
	expect(t, call(h, "POST", commentsPath, edit), 409)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, deletion), 409)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, edit), 200)
	expect(t, call(h, "POST", commentsPath, deletion), 200)
	for _, invalid := range []string{
		commentEdit(35, 30, `"body":"이미 삭제됨"`),
		commentEdit(35, 30, `"deleted":true`),
		commentEdit(35, 32, `"deleted":true`),
		commentEdit(35, 34, `"body":"삭제 이벤트 수정"`),
		response(35, `"body":"아직 해결됨"`),
	} {
		expect(t, call(h, "POST", commentsPath, invalid), 409)
	}
	expect(t, requestAs(h, otherToken, "POST", commentsPath, commentEdit(35, 33, `"deleted":true`)), 409)
	wrong := commentEdit(35, 31, `"body":"다른 대화"`)
	for _, id := range []string{uid(10), uid(30)} {
		expect(t, requestAs(h, otherToken, "POST", commentsPath, strings.Replace(wrong, id, uid(11), 1)), 409)
	}

	// Replies can keep a thread alive after the original message is hidden.
	expect(t, call(h, "POST", commentsPath, response(35, `"resolved":false`)), 200)
	expect(t, call(h, "POST", commentsPath, response(36, `"body":"다시 확인"`)), 200)
	expect(t, call(h, "POST", commentsPath, commentEdit(37, 36, `"deleted":true`)), 200)
	last := commentEdit(38, 31, `"deleted":true`)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, last), 200)
	h = serve(t, root)
	expect(t, call(h, "POST", commentsPath, response(39, `"body":"숨겨진 대화"`)), 409)
	expect(t, call(h, "POST", commentsPath, response(39, `"resolved":true`)), 409)
	for _, body := range []string{first, deletion} {
		expect(t, call(h, "POST", commentsPath, body), 200)
	}
	for _, body := range []string{edit, last} {
		expect(t, requestAs(h, otherToken, "POST", commentsPath, body), 200)
	}
	page := commentPage(t, h, testToken, 0)
	if len(page.Events) != 9 || page.Events[1].Body != "답변" ||
		page.Events[3].Body != "답변 보완" || page.Events[3].Mentions[0] != a.UserID ||
		*page.Events[3].TargetID != uid(31) || !*page.Events[4].Deleted || *page.Events[4].TargetID != uid(30) {
		t.Fatalf("edit, deletion or replay changed history: %+v", page)
	}
}

func TestCommentDeletionIsAtomic(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	expect(t, call(h, "POST", commentsPath, question(b.UserID)), 200)
	for _, invalid := range []string{
		commentEdit(31, 30, `"deleted":false`),
		commentEdit(31, 30, `"deleted":true,"body":"혼합"`),
		commentEdit(31, 30, `"resolved":false`),
		commentEdit(31, 31, `"body":"자기 자신"`),
		response(31, `"deleted":true`),
	} {
		expect(t, call(h, "POST", commentsPath, invalid), 400)
	}
	results := make(chan *httptest.ResponseRecorder, 2)
	for _, n := range []int{31, 32} {
		go func() { results <- call(h, "POST", commentsPath, commentEdit(n, 30, `"deleted":true`)) }()
	}
	a, c := <-results, <-results
	if a.Code == 409 {
		a, c = c, a
	}
	expect(t, a, 200)
	expect(t, c, 409)
}
