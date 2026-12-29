package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/comments"
)

func taggedRow(post, span string) string {
	return strings.Replace(post, `"segments":`, `"rowMention":`+span+`,"segments":`, 1)
}

func TestCommentRowMention(t *testing.T) {
	h, _, b := commentFixture(t, t.TempDir())
	if !commentPage(t, h, testToken, 0).SupportsRowMentions {
		t.Fatal("missing row mention support before first post")
	}
	// Only the second token is associated with the assignment.
	const quote = "🥝 @min @min"
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, quote)))), 200)
	base := strings.Replace(assignmentQuestion(30, b.UserID), fmt.Sprintf("%q", "👩‍💻문장"), fmt.Sprintf("%q", quote), 1)
	for _, span := range []string{
		"[8]", "[8,4,0]", "[null,4]", "[8,null]", "[-1,4]", "[8,1]", "[8,5]", "[8,514]",
		"[1,4]", "[7,4]", "[9223372036854775807,4]", "[8,9223372036854775807]",
	} {
		expect(t, call(h, "POST", commentsPath, taggedRow(base, span)), 400)
	}
	post := taggedRow(base, "[8,4]")
	repeated := strings.Replace(post, `"@min 이`, `"@min @min 이`, 1)
	for _, invalid := range []string{
		strings.Replace(post, `"assignment":true,`, "", 1),
		strings.Replace(post, `"start":0`, `"start":1`, 1),
		strings.Replace(post, `"start":0`, `"start":0,"prefix":"앞"`, 1),
		strings.Replace(post, `"start":0`, `"start":0,"suffix":"뒤"`, 1),
		strings.Replace(post, `"segments"`, `"withoutSelection":true,"segments"`, 1),
		strings.Replace(post, quote, "🥝 @min @ab🥝", 1),
		strings.Replace(post, quote, "🥝 @min @a b", 1),
		strings.Replace(post, quote, "🥝 @min @min\u0301", 1),
		strings.Replace(post, quote, "🥝 @min @jun", 1),
		strings.Replace(post, `"@min 이`, `"@mini 이`, 1),
		strings.Replace(post, `,"mentionRanges":[[0,4,0]]`, "", 1),
		strings.Replace(repeated, "[0,4,0]", "[5,4,0]", 1),
		strings.Replace(repeated, "[0,4,0]", "[0,4,0],[5,4,0]", 1),
	} {
		expect(t, call(h, "POST", commentsPath, invalid), 400)
	}
	expect(t, call(h, "POST", commentsPath, repeated), 200)
	page := commentPage(t, h, otherToken, 0)
	if len(page.Events) != 1 || !page.Events[0].Assignment || page.Events[0].Anchor == nil ||
		page.Events[0].Anchor.RowMention == nil || *page.Events[0].Anchor.RowMention != [2]int{8, 4} {
		t.Fatalf("lost selected occurrence: %+v", page)
	}
}

func TestCommentRowMentionSnapshot(t *testing.T) {
	h, a, b := commentFixture(t, t.TempDir())
	c := login(t, h, "c", thirdToken)
	const quote = "문장 @min"
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, quote)))), 200)
	post := strings.Replace(assignmentQuestion(30, b.UserID), fmt.Sprintf("%q", "👩‍💻문장"), fmt.Sprintf("%q", quote), 1)
	expect(t, call(h, "POST", commentsPath, taggedRow(post, "[3,4]")), 200)
	edit := `"body":"@min 수정","mentions":[%q],"mentionRanges":[[0,4,0]]`
	expect(t, call(h, "POST", commentsPath, commentEdit(31, 30, fmt.Sprintf(edit, b.UserID))), 200)
	invite := func() comments.Event {
		t.Helper()
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "viewer")), 200)
		path := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/comments"
		page := commentPageAt(t, h, thirdToken, path, 0)
		if len(page.Events) != 1 || page.Events[0].Anchor == nil || page.Events[0].Validate() != nil {
			t.Fatalf("invalid snapshot: %+v", page)
		}
		expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+c.UserID, ""), 200)
		return page.Events[0]
	}
	if e := invite(); !e.Assignment || e.Anchor.RowMention == nil || *e.Anchor.RowMention != [2]int{3, 4} {
		t.Fatal("same recipient lost the tag", e)
	}
	expect(t, call(h, "POST", commentsPath, commentEdit(32, 30, fmt.Sprintf(edit, a.UserID))), 200)
	if e := invite(); e.Assignment || e.Anchor.RowMention != nil {
		t.Fatal("tag transferred by changing the recipient", e)
	}
	expect(t, call(h, "POST", commentsPath, commentEdit(33, 30, fmt.Sprintf(edit, b.UserID))), 200)
	expect(t, call(h, "POST", changes, op(3, document(10, 2, line(20, 0, "내용 변경")))), 200)
	if e := invite(); !e.Assignment || e.Anchor.RowMention != nil || e.Anchor.Segments[0].Quote != "이전 인용 비공개" {
		t.Fatal("tag leaked into a hidden quote", e)
	}
}

func TestAgentRowMentionSelection(t *testing.T) {
	h, a := mentionFixture(t)
	const quote = "선택 @편집자"
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, quote)))), 200)
	post := mentionPost(singleRowQuestion(30, 10, 20, quote, "@편집자 다듬어 줘"), a)
	task, input := startEditContext(t, h, taggedRow(post, "[3,4]"))
	var in agentInput
	if json.Unmarshal([]byte(input), &in) != nil || len(in.SelectedRows) != 1 ||
		in.SelectedRows[0] != (agentSelection{"s1", quote}) || task.links != nil || task.targets["s1"].Quote != quote {
		t.Fatal("missing row context or unexpected access", input)
	}
}
