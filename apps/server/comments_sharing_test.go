package main

import (
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"unicode/utf16"

	"github.com/clipperhouse/uax29/v2/graphemes"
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

func TestCommentSnapshotDistinguishesRepeatedQuotes(t *testing.T) {
	// The receiving editor won't get the old context. Decide whether the
	// quoted occurrence survived while both the context and the row exist.
	const prefix = "항을 기록합니다. 다음 항목 "
	const gap = " · 🧑🏿‍🚀 긴 문서의 검토 사" + prefix
	const fullSuffix = " 인용문을 확인하는 사례입니다"
	const astronauts = "🧑🏿‍🚀🧑🏿‍🚀🧑🏿‍🚀🧑🏿‍🚀"
	const maxSuffix = astronauts + astronauts + "12345678" // 16 characters, 128 bytes.
	characters := func(text string) []string {
		var parts []string
		it := graphemes.FromString(text)
		for it.Next() {
			parts = append(parts, it.Value())
		}
		return parts
	}
	for _, tc := range []struct {
		name, before, quote, after, current string
		visible                             bool
	}{
		{"second deleted", "일정, ", "일정", "", "일정, ", false},
		{"first survives", "", "일정", ", 일정", "일정, ", true},
		{"first deleted", "", "일정", ", 일정", ", 일정", false},
		{"second survives", "일정, ", "일정", "", ", 일정", true},
		{"inserted space", "검토 ", "일정", " ", "검토  일정 ", true},
		{"inserted emoji suffix", "검토 ", "일정", astronauts, "검토 " + astronauts + "일정" + astronauts, true},
		{"short emoji context", "검토 ", "일정", astronauts, "검토 " + astronauts + "추가 일정" + astronauts, true},
		{"full emoji context", "일정, ", "일정", maxSuffix + " 후속", "일정, " + maxSuffix + " 후속", false},
		{"inserted punctuation", "", "일정", ".", ".일정.", true},
		{"interior deleted", "일정 완료" + gap, "일정", " 완료", "일정 완료" + gap + " 완료", false},
		{"same context elsewhere", prefix + "일정 완료" + gap, "일정", " 완료", prefix + "일정 완료" + gap + " 완료", false},
		{"bounded suffix", "일정, ", "일정", fullSuffix + " 후속", "일정, " + fullSuffix + " 후속", false},
		{"second removed after insertion", "일정 완료" + gap, "일정", " 완료", "앞 일정 완료" + gap + " 완료", false},
		{"first removed after insertion", "일정 ", "완료", gap + "일정 완료", "앞 일정 " + gap + "일정 완료", false},
		{"same offset with unrelated gap", "앞 문장 ", "대상", fullSuffix, "앞 문장 대상 유지. 앞 문장 " + fullSuffix, true},
		{"whole quote moved", "일정 완료" + gap, "일정", " 완료", "앞 일정 완료" + gap + "일정 완료", true},
		{"prefix changed", "검토 ", "일정", " 완료", "일정 완료입니다.", true},
		{"combining jamo", "👩🏾‍🚀 가 한 ", "한", "글", "👩🏾‍🚀 가 한 글", false},
		{"quote at same offset", "계획 ", "일정", "일정 확인", "계획 일정 확인", true},
		{"short shifted gap", "앞 문장 ", "대상", " 뒤 문장", "추가 대상 · 앞 문장  뒤 문장", false},
		{"short gap at end", "앞 문장 ", "대상", "", "추가 대상 · 앞 문장 ", false},
		{"short gap at start", "", "대상", " 뒤 문장", " 뒤 문장 · 추가 대상", false},
		{"inserted duplicate", "앞 문장 ", "대상", " 뒤 문장", "추가 대상 · 앞 문장 대상 뒤 문장", true},
		{"both neighbours edited", "앞 문장 ", "대상", " 뒤 문장", "앞 문장 바뀐 대상 새 뒤 문장", true},
		{"neighbours joined elsewhere", "안녕 ", "일정", " 완료", "우리 일정 완료. 안녕  완료", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h := serve(t, t.TempDir())
			b := login(t, h, "b", otherToken)
			initial := line(20, 0, tc.before+tc.quote+tc.after)
			expect(t, call(h, "POST", changes, op(1, document(10, 0, initial))), 200)
			before, after := characters(tc.before), characters(tc.after)
			// Use the same 16-character context window for these fixtures.
			before = before[max(0, len(before)-16):]
			after = after[:min(16, len(after))]
			question := fmt.Sprintf(`{"id":%q,"threadID":%q,"documentID":%q,"body":"논의",
				"anchor":{"segments":[{"rowID":%q,"start":%d,"quote":%q,"prefix":%q,"suffix":%q}]}}`,
				uid(30), uid(30), uid(10), uid(20), len(utf16.Encode([]rune(tc.before))), tc.quote, strings.Join(before, ""), strings.Join(after, ""))
			expect(t, call(h, "POST", commentsPath, question), 200)
			expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, tc.current)))), 200)
			expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
			alias := spaces + "/" + guestWorkspace(t, h, otherToken).ID
			page := commentPageAt(t, h, otherToken, alias+"/comments", 0)
			if len(page.Events) != 1 || page.Events[0].Body != "논의" ||
				page.Events[0].Anchor == nil || len(page.Events[0].Anchor.Segments) != 1 {
				t.Fatal("missing conversation")
			}
			segment := page.Events[0].Anchor.Segments[0]
			row, quote := uid(20), tc.quote
			if !tc.visible {
				row, quote = uid(30), "이전 인용 비공개"
			}
			if segment.RowID != row || segment.Quote != quote || segment.Prefix != "" || segment.Suffix != "" {
				t.Fatalf("unexpected projected anchor %+v", segment)
			}
		})
	}
}

func TestCommentSnapshotFreezesMovedQuotes(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	const before = "가 일정 확인 · 나 일정 마감"
	const insert = "👩‍💻 앞입력 "
	first := line(20, 0, before) + "," + line(21, 1, "👩‍💻문장")
	expect(t, call(h, "POST", changes, op(1, document(10, 0, first))), 200)
	post := fmt.Sprintf(`{"id":%q,"threadID":%q,"documentID":%q,"body":"두 번째 일정",
		"anchor":{"segments":[{"rowID":%q,"start":12,"quote":"일정","prefix":"가 일정 확인 · 나 ","suffix":" 마감"},
			{"rowID":%q,"start":5,"quote":"문장","prefix":"👩‍💻","suffix":""}]}}`,
		uid(30), uid(30), uid(10), uid(20), uid(21))
	expect(t, call(h, "POST", commentsPath, post), 200)
	path := documentCollaborators(10)
	expect(t, call(h, "PUT", path, shareRequest(b.Email, "viewer")), 200)
	old := spaces + "/" + guestWorkspace(t, h, otherToken).ID + "/comments"

	// Reopen a pre-offset database. Its earlier invitation must replay unchanged.
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	var upgraded bool
	err = db.QueryRow("SELECT EXISTS(SELECT 1 FROM pragma_table_info('projected_comments') WHERE name='anchor_starts')").Scan(&upgraded)
	if err != nil {
		t.Fatal(err)
	}
	if upgraded {
		sqlExec(t, db, "ALTER TABLE projected_comments DROP COLUMN anchor_starts")
	}
	db.Close()
	check := func(token, endpoint string, start, next int64) {
		t.Helper()
		event := commentPageAt(t, h, token, endpoint, 0).Events[0]
		parts := event.Anchor.Segments
		if len(parts) != 2 || parts[0].Start == nil || parts[1].Start == nil {
			t.Fatal("missing segment positions")
		}
		if *parts[0].Start != start || *parts[1].Start != next ||
			parts[0].Quote != "일정" || parts[0].Prefix != "" || parts[0].Suffix != "" || parts[1].Prefix != "" {
			t.Fatalf("expected UTF-16 starts %d, %d with context removed, got %d, %d",
				start, next, *parts[0].Start, *parts[1].Start)
		}
		search := searchResult(t, h, token, strings.TrimSuffix(endpoint, "/comments")+"/search-text")
		if len(search.Comments) != 1 || search.Comments[0].RowID != uid(20) ||
			search.Comments[0].Start == nil || *search.Comments[0].Start != start {
			t.Fatal("search position does not match the invitation", search.Comments)
		}
	}
	check(otherToken, old, 12, 5)
	// The first copy now sits at the second copy's old UTF-16 offset.
	pasted := line(20, 0, insert+before) + "," + line(21, 1, "새 👩‍💻문장")
	expect(t, call(h, "POST", changes, op(2, document(10, 1, pasted))), 200)
	expect(t, call(h, "PUT", path, shareRequest(c.Email, "editor")), 200)
	fresh := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/comments"
	check(thirdToken, fresh, 22, 7)
	expect(t, call(h, "POST", changes, op(3, document(10, 2, first))), 200)
	h = serve(t, root)
	check(otherToken, old, 12, 5)
	check(thirdToken, fresh, 22, 7)
	source := commentPage(t, h, testToken, 0).Events[0].Anchor.Segments[0]
	if *source.Start != 12 || source.Prefix != "가 일정 확인 · 나 " || source.Suffix != " 마감" {
		t.Fatal("document invitations changed the source quote")
	}
}
