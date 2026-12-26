package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

const (
	commentsPath = prefix + "/comments"
	membersPath  = prefix + "/members"
)

func commentFixture(t *testing.T, root string) (*server, catalog.Profile, catalog.Profile) {
	t.Helper()
	h := serve(t, root)
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	sqlExec(t, fixtureDB(t, h), "INSERT INTO memberships VALUES(?,?,'admin')", b.UserID, a.PersonalOrganizationID)
	initial := op(1, document(10, 0, line(20, 0, "👩‍💻문장")+","+line(21, 1, "예시입니다.")), document(11, 0, line(22, 0, "다른 문서")))
	expect(t, call(h, "POST", changes, initial), 200)
	return h, a, b
}

func question(mention string) string {
	return fmt.Sprintf(`{"id":%q,"threadID":%q,"documentID":%q,
		"anchor":{"segments":[{"rowID":%q,"start":5,"quote":"문장","prefix":"👩‍💻","suffix":""},
			{"rowID":%q,"start":0,"quote":"예시","prefix":"","suffix":"입니다."}]},
		"body":"이 부분 확인해 주실래요?","mentions":[%q]}`, uid(30), uid(30), uid(10), uid(20), uid(21), mention)
}

func response(n int, action string) string {
	return fmt.Sprintf(`{"id":%q,"threadID":%q,"documentID":%q,%s}`, uid(n), uid(30), uid(10), action)
}

func commentPage(t *testing.T, h *server, token string, after int) comments.Page {
	t.Helper()
	return commentPageAt(t, h, token, commentsPath, after)
}

func commentPageAt(t *testing.T, h *server, token, endpoint string, after int) comments.Page {
	t.Helper()
	path := fmt.Sprintf("%s?after=%d", endpoint, after)
	raw := expect(t, requestAs(h, token, "GET", path, ""), 200)
	var page comments.Page
	if err := json.Unmarshal([]byte(raw), &page); err != nil || page.Events == nil {
		t.Fatalf("invalid comment page %s (%v)", raw, err)
	}
	return page
}

func TestSharedCommentsPreserveDocumentHistory(t *testing.T) {
	root := t.TempDir()
	h, a, b := commentFixture(t, root)
	raw := expect(t, requestAs(h, otherToken, "GET", membersPath, ""), 200)
	var list struct {
		Members []catalog.Collaborator `json:"members"`
	}
	if json.Unmarshal([]byte(raw), &list) != nil || len(list.Members) != 2 ||
		list.Members[0].UserID != a.UserID || list.Members[1].Email != b.Email {
		t.Fatal(raw)
	}
	post := question(b.UserID)
	expect(t, call(h, "POST", commentsPath, post), 200)
	if retry := expect(t, call(h, "POST", commentsPath, strings.TrimSpace(post)+"\n"), 200); retry != `{"seq":1}` {
		t.Fatal(retry)
	}
	expect(t, requestAs(h, otherToken, "POST", commentsPath, post), 409)
	expect(t, call(h, "POST", commentsPath, strings.Replace(post, "확인", "수정", 1)), 409)
	first := commentPage(t, h, otherToken, 0)
	if len(first.Events) != 1 || first.HasMore {
		t.Fatal(first)
	}
	e := first.Events[0]
	if e.AuthorID != a.UserID || e.AuthorEmail != a.Email || e.CreatedAt.IsZero() || e.CreatedAt.Nanosecond() != 0 ||
		e.ID != uid(30) || e.Seq != 1 || e.Resolved != nil || e.Body != "이 부분 확인해 주실래요?" ||
		e.Anchor == nil || len(e.Anchor.Segments) != 2 || *e.Anchor.Segments[0].Start != 5 ||
		e.Anchor.Segments[1].Quote != "예시" || len(e.Mentions) != 1 || e.Mentions[0] != b.UserID {
		t.Fatalf("missing author, anchor or mention: %+v", e)
	}

	// A comment must not advance the document base. The original quote survives a row deletion.
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(21, 0, "변경"), 20))), 200)
	reply := response(31, `"body":"확인했어요.\n고맙습니다."`)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, reply), 200)
	expect(t, call(h, "POST", commentsPath, response(32, `"resolved":true`)), 200)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, response(33, `"body":"다음"`)), 409)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, response(34, `"resolved":false`)), 200)
	expect(t, call(h, "POST", commentsPath, response(33, `"body":"다음"`)), 200)
	reopened := serve(t, root)
	if retry := expect(t, call(reopened, "POST", commentsPath, post), 200); retry != `{"seq":1}` {
		t.Fatal(retry)
	}
	rest := commentPage(t, reopened, testToken, 1)
	if len(rest.Events) != 4 || rest.HasMore || rest.Events[0].Seq != 2 || rest.Events[0].AuthorID != b.UserID ||
		rest.Events[0].Anchor != nil || rest.Events[0].Mentions == nil ||
		rest.Events[1].Resolved == nil || !*rest.Events[1].Resolved ||
		rest.Events[2].Resolved == nil || *rest.Events[2].Resolved || rest.Events[3].Body != "다음" {
		t.Fatalf("unexpected discussion: %+v", rest)
	}
	if len(events(t, reopened, 0).Events) != 2 || len(commentPage(t, reopened, otherToken, 5).Events) != 0 {
		t.Fatal("document and comment cursors interfered")
	}
	expect(t, call(reopened, "GET", commentsPath+"?after=6", ""), 409)
}

func TestCommentAuthorizationAndQuota(t *testing.T) {
	h, a, b := commentFixture(t, t.TempDir())
	outsider := login(t, h, "c", thirdToken)
	post := question(b.UserID)
	for _, token := range []string{"", thirdToken} {
		status := 404
		if token == "" {
			status = 401
		}
		expect(t, requestAs(h, token, "GET", membersPath, ""), status)
		expect(t, requestAs(h, token, "GET", commentsPath, ""), status)
		expect(t, requestAs(h, token, "POST", commentsPath, post), status)
	}
	unpublished := strings.Replace(prefix, ws, other, 1)
	expect(t, requestAs(h, otherToken, "GET", unpublished+"/members", ""), 404)
	expect(t, requestAs(h, otherToken, "GET", unpublished+"/comments", ""), 404)
	expect(t, call(h, "GET", unpublished+"/comments", ""), 200)
	expect(t, call(h, "POST", unpublished+"/comments", post), 409)
	expect(t, call(h, "POST", commentsPath, question(outsider.UserID)), 409)
	expect(t, call(h, "POST", commentsPath, strings.Replace(post, uid(21), uid(22), 1)), 409)
	expect(t, call(h, "POST", commentsPath, response(31, `"body":"reply"`)), 409)

	used := h.quota.usage[a.PersonalOrganizationID]
	before := used.used
	expect(t, call(h, "POST", commentsPath, post), 200)
	if got, err := h.countBytes(t.Context(), a.PersonalOrganizationID); err != nil || got != used.used || got <= before {
		t.Fatalf("comment quota after restart: %d %v", got, err)
	}
	expect(t, call(h, "POST", commentsPath, strings.Replace(response(31, `"body":"reply"`), uid(10), uid(11), 1)), 409)
	sqlExec(t, fixtureDB(t, h), "DELETE FROM memberships WHERE user_id=? AND organization_id=?", b.UserID, a.PersonalOrganizationID)
	expect(t, requestAs(h, otherToken, "GET", commentsPath, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, response(32, `"resolved":true`)), 404)
	expect(t, call(h, "POST", commentsPath, strings.ReplaceAll(post, uid(30), uid(33))), 409)
	used.used = maxOrganizationBytes
	expect(t, call(h, "POST", commentsPath, post), 200)
	expect(t, call(h, "POST", commentsPath, response(31, `"body":"reply"`)), 507)
}

func TestConcurrentCommentPollingAndPagination(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	done := make(chan *httptest.ResponseRecorder, 1)
	go func() { done <- requestAs(h, otherToken, "GET", commentsPath+"?wait=20", "") }()
	dir := filepath.Join(h.root, ws, "comments")
	waitForSubscriber(t, h, dir)
	expect(t, call(h, "POST", commentsPath, question(b.UserID)), 200)
	select {
	case got := <-done:
		if raw := expect(t, got, 200); !strings.Contains(raw, `"seq":1`) {
			t.Fatal(raw)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("comment poll did not wake")
	}
	results := make(chan *httptest.ResponseRecorder, 20)
	for n := range 20 {
		token := []string{testToken, otherToken}[n%2]
		go func() {
			results <- requestAs(h, token, "POST", commentsPath, response(50+n, `"body":"확인"`))
		}()
	}
	for range 20 {
		expect(t, <-results, 200)
	}
	first := commentPage(t, h, testToken, 0)
	last := commentPage(t, h, otherToken, 16)
	if len(first.Events) != 16 || !first.HasMore || len(last.Events) != 5 || last.HasMore {
		t.Fatal("incorrect page boundaries")
	}
	seen := make(map[string]bool)
	for i, e := range append(first.Events, last.Events...) {
		if e.Seq != int64(i+1) || seen[e.ID] {
			t.Fatalf("gap or duplicate sequence: %+v", e)
		}
		seen[e.ID] = true
	}
	go func() { done <- requestAs(h, otherToken, "GET", commentsPath+"?after=21&wait=20", "") }()
	waitForSubscriber(t, h, dir)
	expect(t, requestAs(h, otherToken, "DELETE", "/v1/session", ""), 204)
	h.notify(dir)
	select {
	case got := <-done:
		expect(t, got, 401)
	case <-time.After(3 * time.Second):
		t.Fatal("revoked comment poll did not wake")
	}
}

func TestInvalidCommentPost(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	post := question(b.UserID)
	for _, invalid := range []string{
		`{}`, `null`, `{"body": "unfinished`,
		strings.Replace(post, "{", `{"authorID":"`+b.UserID+`",`, 1),
		strings.Replace(post, "{", `{"seq":1,`, 1),
		strings.Replace(post, "{", `{"createdAt":"2001-01-01T00:00:00Z",`, 1),
		strings.Replace(post, "{", `{"id":1,`, 1),
		strings.Replace(post, uid(30), strings.ToLower(uid(30)), 1),
		strings.Replace(post, uid(21), uid(20), 1),
		strings.Replace(post, `"start":5`, `"start":-1`, 1),
		strings.Replace(post, `"start":5`, `"start":67108865`, 1),
		strings.Replace(post, `"start":5,`, "", 1),
		strings.Replace(post, "문장", "", 1),
		strings.Replace(post, "문장", `\u0000`, 1),
		strings.Replace(post, b.UserID, b.UserID+`","`+b.UserID, 1),
		strings.Replace(post, uid(30), uid(31), 1),
		response(30, `"body":"missing anchor"`),
		response(31, `"body":"\u200B"`),
		response(31, `"body":" \t\n"`),
		response(31, `"body":"message\u0000"`),
		response(31, `"body":"message","resolved":false`),
		response(31, `"resolved":true,"mentions":["`+b.UserID+`"]`),
	} {
		expect(t, call(h, "POST", commentsPath, invalid), 400)
	}
	for _, large := range []string{
		strings.Repeat(" ", comments.MaxRequest+1),
		strings.Replace(post, "확인", strings.Repeat("a", 16<<10), 1),
		strings.Replace(post, "문장", strings.Repeat("a", 16<<10), 1),
		strings.Replace(post, "👩‍💻", strings.Repeat("a", 129), 1),
	} {
		expect(t, call(h, "POST", commentsPath, large), 413)
	}
	if len(commentPage(t, h, testToken, 0).Events) != 0 {
		t.Fatal("invalid post advanced the event log")
	}
}

func TestCommentPollStopsOnTrash(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	path := strings.Replace(prefix, ws, other, 1)
	payload := strings.Replace(op(1, document(10, 0, line(20, 0, "문장")+","+line(21, 1, "예시"))), ws, other, 1)
	expect(t, call(h, "POST", path+"/changes", payload), 200)
	expect(t, call(h, "POST", path+"/comments", question(b.UserID)), 200)
	done := make(chan *httptest.ResponseRecorder, 1)
	go func() { done <- requestAs(h, otherToken, "GET", path+"/comments?after=1&wait=20", "") }()
	waitForSubscriber(t, h, filepath.Join(h.root, other, "comments"))
	expect(t, call(h, "PATCH", path, `{"revision":0,"deleted":true}`), 200)
	select {
	case got := <-done:
		expect(t, got, 404)
	case <-time.After(3 * time.Second):
		t.Fatal("comment poll did not wake when trashed")
	}
	expect(t, call(h, "GET", path+"/members", ""), 404)
	expect(t, call(h, "POST", path+"/comments", response(32, `"body":"reply"`)), 404)
	expect(t, call(h, "PATCH", path, `{"revision":1,"deleted":false}`), 200)
	if raw := expect(t, call(h, "GET", path+"/comments", ""), 200); !strings.Contains(raw, uid(30)) {
		t.Fatal("restoring the workspace lost the discussion")
	}
}

func TestMembershipRevokedBeforeDeliveringPage(t *testing.T) {
	h, a, b := commentFixture(t, t.TempDir())
	expect(t, call(h, "POST", commentsPath, question(b.UserID)), 200)
	req := httptest.NewRequestWithContext(withUser(t.Context(), b.UserID), "GET", changes, nil)
	req.SetPathValue("workspace", ws)
	req.Header.Set("Authorization", "Bearer "+otherToken)
	space, ok := h.dataWorkspace(httptest.NewRecorder(), req)
	if !ok {
		t.Fatal("initial authorization failed")
	}
	dir := filepath.Join(h.root, space.SourceID)
	// Simulate revocation between the first authorization and the read slot.
	sqlExec(t, fixtureDB(t, h), "DELETE FROM memberships WHERE user_id=? AND organization_id=?", b.UserID, a.PersonalOrganizationID)
	// Each stream has one event. Revocation wins over a full page, an empty page and a cursor error.
	for _, after := range []int64{0, 1, 2} {
		for _, allowEmpty := range []bool{false, true} {
			t.Run(fmt.Sprintf("after=%d/allowEmpty=%t", after, allowEmpty), func(t *testing.T) {
				doc, discussion := httptest.NewRecorder(), httptest.NewRecorder()
				h.sendPage(doc, req, space, dir, after, allowEmpty)
				h.sendComments(discussion, req, space, dir, after, allowEmpty)
				expect(t, doc, 404)
				expect(t, discussion, 404)
			})
		}
	}
}
