package main

import (
	"fmt"
	"slices"
	"strings"
	"testing"

	"r6/server/internal/comments"
)

func pickedQuestion(id int, user, ranges string) string {
	root := singleRowQuestion(id, 10, 20, "👩‍💻문장", "@min @min")
	return strings.TrimSuffix(root, "}") + fmt.Sprintf(`,"mentions":[%q],"mentionRanges":%s}`, user, ranges)
}

func TestCommentMentionRangesOnShutdown(t *testing.T) {
	h := serve(t, t.TempDir())
	close(h.stopping)
	raw := expect(t, call(h, "GET", commentsPath+"?wait=20", ""), 200)
	if raw != `{"events":[],"hasMore":false,"supportsAgents":true,"supportsAgentEdits":true,"supportsMentionRanges":true,"supportsAssignments":true,"supportsRowMentions":true}` {
		t.Fatal("range support missing on shutdown", raw)
	}
}

func TestInvalidCommentMentionRanges(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	for _, ranges := range []string{
		"[[0,4]]", "[[0,4,0,0]]", "[[0,4,0.5]]", "[0,4,0]",
		"[[null,4,0]]", "[[0,4,null]]",
		"[[-1,4,0]]", "[[0,1,0]]", "[[1,3,0]]", "[[5,5,0]]",
		"[[0,4,-1]]", "[[0,4,1]]", "[[0,4,0],[0,4,0]]", "[[5,4,0],[0,4,0]]",
		"[[0,6,0]]", "[[9223372036854775807,2,0]]", "[[0,9223372036854775807,0]]",
	} {
		expect(t, call(h, "POST", commentsPath, pickedQuestion(30, b.UserID, ranges)), 400)
	}
	for _, action := range []string{`"resolved":false`, `"deleted":true,"targetID":"` + uid(30) + `"`} {
		expect(t, call(h, "POST", commentsPath, response(31, action+`,"mentionRanges":[[0,2,0]]`)), 400)
	}
	if len(commentPage(t, h, testToken, 0).Events) != 0 {
		t.Fatal("invalid ranges advanced the comment log")
	}
}

func TestMentionRangesStoredSize(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	// Fill the request exactly. The stored anchor also needs its default prefix and suffix.
	const count = 8192
	root := singleRowQuestion(30, 10, 20, "", strings.Repeat("@a", count))
	ranges := make([]string, count)
	for i := range ranges {
		ranges[i] = fmt.Sprintf("[%d,2,0]", 2*i)
	}
	raw := strings.TrimSuffix(root, "}") + fmt.Sprintf(`,"mentions":[%q],"mentionRanges":[%s]}`, b.UserID, strings.Join(ranges, ","))
	space := comments.MaxRequest - len(raw)
	if space <= 0 || space > 2*(16<<10) {
		t.Fatal("unexpected size of request", len(raw))
	}
	quote := strings.Repeat(`\"`, space/2) + strings.Repeat("a", space%2)
	raw = strings.Replace(raw, `"quote":""`, `"quote":"`+quote+`"`, 1)
	expect(t, call(h, "POST", commentsPath, raw), 413)
	if len(commentPage(t, h, testToken, 0).Events) != 0 {
		t.Fatal("stored an unreadable event")
	}
}

func TestCommentMentionRangeSnapshot(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	c := login(t, h, "c", thirdToken)
	post := func(body string) { t.Helper(); expect(t, call(h, "POST", commentsPath, body), 200) }
	post(pickedQuestion(30, b.UserID, "[[5,4,0]]"))
	selected := fmt.Sprintf(`"body":"@min @min","mentions":[%q],"mentionRanges":[[0,4,0]]`, b.UserID)
	post(commentEdit(31, 30, selected))
	post(response(32, selected))
	post(commentEdit(33, 32, `"body":"@min @min"`))
	post(pickedQuestion(40, b.UserID, "[[5,4,0]]"))
	post(strings.ReplaceAll(response(41, `"body":"남은 답글"`), uid(30), uid(40)))
	post(strings.ReplaceAll(commentEdit(42, 40, `"deleted":true`), uid(30), uid(40)))
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "editor")), 200)
	path := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/comments"
	page := commentPageAt(t, h, thirdToken, path, 0)
	if !page.SupportsMentionRanges || len(page.Events) != 5 ||
		!slices.Equal(page.Events[0].MentionRanges, [][3]int{{0, 4, 0}}) ||
		page.Events[1].ID != uid(32) || page.Events[2].Body != "삭제된 댓글" {
		t.Fatalf("wrong invitation snapshot: %+v", page)
	}
	for _, e := range page.Events[1:] {
		if len(e.MentionRanges) != 0 || len(e.Mentions) != 0 {
			t.Fatalf("old mention survived replacement: %+v", e)
		}
	}
	reply := response(43, selected)
	for range 2 {
		raw := expect(t, requestAs(h, thirdToken, "POST", path, reply), 200)
		if raw != `{"seq":6}` {
			t.Fatal("wrong projected receipt", raw)
		}
	}
	for _, delta := range []comments.Page{commentPage(t, h, testToken, 7), commentPageAt(t, h, thirdToken, path, 5)} {
		if len(delta.Events) != 1 || !slices.Equal(delta.Events[0].MentionRanges, [][3]int{{0, 4, 0}}) {
			t.Fatalf("reply lost its range: %+v", delta)
		}
	}
}

func TestCommentMentionRanges(t *testing.T) {
	root := t.TempDir()
	h, _, b := commentFixture(t, root)
	empty := expect(t, call(h, "GET", commentsPath, ""), 200)
	// The first token was pasted. Only the second one was picked.
	selected := pickedQuestion(30, b.UserID, "[[5,4,0]]")
	post := func(body string, seq int) {
		t.Helper()
		if got := expect(t, call(h, "POST", commentsPath, body), 200); got != fmt.Sprintf(`{"seq":%d}`, seq) {
			t.Fatalf("unexpected receipt: %s", got)
		}
	}
	post(selected, 1)
	legacy := response(31, fmt.Sprintf(`"body":"@min","mentions":[%q]`, b.UserID))
	post(legacy, 2)
	h = serve(t, root)
	post(selected, 1)
	post(legacy, 2)
	expect(t, call(h, "POST", commentsPath, pickedQuestion(30, b.UserID, "[[0,4,0]]")), 409)
	page := expect(t, requestAs(h, otherToken, "GET", commentsPath, ""), 200)
	for _, raw := range []string{empty, page} {
		if !strings.Contains(raw, `"supportsMentionRanges":true`) {
			t.Fatal("missing range support", raw)
		}
	}
	if !strings.Contains(page, `"mentionRanges":[[5,4,0]]`) || strings.Count(page, `"mentionRanges"`) != 1 {
		t.Fatal("picked occurrence changed or plain text was marked", page)
	}
}
