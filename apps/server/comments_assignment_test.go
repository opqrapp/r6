package main

import (
	"fmt"
	"strings"
	"testing"
)

func assignmentQuestion(id int, user string) string {
	root := singleRowQuestion(id, 10, 20, "👩‍💻문장", "@min 이 행을 할당합니다.")
	return strings.TrimSuffix(root, "}") + fmt.Sprintf(`,"assignment":true,"mentions":[%q],"mentionRanges":[[0,4,0]]}`, user)
}

func TestCommentAssignment(t *testing.T) {
	h, a, b := commentFixture(t, t.TempDir())
	if !commentPage(t, h, testToken, 0).SupportsAssignments {
		t.Fatal("missing assignment support before first post")
	}
	post := assignmentQuestion(30, b.UserID)
	mention := fmt.Sprintf(`"body":"@min","mentions":[%q],"assignment":true`, b.UserID)
	quote := fmt.Sprintf("%q", "👩‍💻문장")
	blank := strings.Replace(post, quote, `"빈 행"`, 1)
	plain := singleRowQuestion(30, 10, 20, "문장", "할당")
	for _, invalid := range []string{
		response(31, mention),
		commentEdit(32, 30, mention),
		strings.TrimSuffix(question(b.UserID), "}") + `,"assignment":true}`,
		strings.Replace(post, quote, `"  "`, 1),
		strings.Replace(blank, `"segments"`, `"emptyRow":true,"withoutSelection":true,"segments"`, 1),
		strings.TrimSuffix(plain, "}") + fmt.Sprintf(`,"mentions":[%q,%q],"assignment":true}`, a.UserID, b.UserID),
		strings.TrimSuffix(plain, "}") + `,"assignment":true}`,
		strings.TrimSuffix(post, "}") + fmt.Sprintf(`,"agentRevisions":{%q:%q}}`, b.UserID, uid(42)),
	} {
		expect(t, call(h, "POST", commentsPath, invalid), 400)
	}
	expect(t, call(h, "POST", commentsPath, assignmentQuestion(30, a.UserID)), 409)
	expect(t, call(h, "POST", commentsPath, assignmentQuestion(30, uid(55))), 409)
	expect(t, call(h, "POST", commentsPath, post), 200)
	expect(t, requestAs(h, otherToken, "POST", commentsPath, response(31, `"resolved":true`)), 200)
	page := commentPage(t, h, otherToken, 0)
	if !page.SupportsAssignments || len(page.Events) != 2 || !page.Events[0].Assignment ||
		len(page.Events[0].Mentions) != 1 || page.Events[0].Mentions[0] != b.UserID ||
		page.Events[1].Assignment || page.Events[1].Resolved == nil || !*page.Events[1].Resolved {
		t.Fatalf("invalid assignment or resolution: %+v", page)
	}
}

func TestCommentAssignmentRoleChange(t *testing.T) {
	h, _, _ := commentFixture(t, t.TempDir())
	c := login(t, h, "c", thirdToken)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "editor")), 200)
	original := assignmentQuestion(30, c.UserID)
	expect(t, call(h, "POST", commentsPath, original), 200)
	finish := pendingUpload(t, h, testToken, "POST", commentsPath, assignmentQuestion(31, c.UserID))
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "viewer")), 200)
	finish(409)
	// The existing receipt is still valid. Ordinary mentions may reach a viewer.
	if got := expect(t, call(h, "POST", commentsPath, original), 200); got != `{"seq":1}` {
		t.Fatal(got)
	}
	expect(t, call(h, "POST", commentsPath, pickedQuestion(32, c.UserID, "[[0,4,0]]")), 200)
	path := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/comments"
	page := commentPageAt(t, h, thirdToken, path, 0)
	if len(page.Events) != 2 || !page.Events[0].Assignment || page.Events[1].Assignment {
		t.Fatalf("wrong document assignments: %+v", page)
	}
}

func TestCommentAssignmentSnapshot(t *testing.T) {
	h, a, b := commentFixture(t, t.TempDir())
	c := login(t, h, "c", thirdToken)
	post := func(body string) { t.Helper(); expect(t, call(h, "POST", commentsPath, body), 200) }
	post(assignmentQuestion(30, b.UserID))
	post(commentEdit(31, 30, fmt.Sprintf(`"body":"수정","mentions":[%q]`, b.UserID)))
	post(assignmentQuestion(40, b.UserID))
	change := commentEdit(41, 40, fmt.Sprintf(`"body":"새 멘션","mentions":[%q]`, a.UserID))
	post(strings.ReplaceAll(change, uid(30), uid(40)))
	post(assignmentQuestion(50, b.UserID))
	post(strings.ReplaceAll(response(51, `"body":"답글"`), uid(30), uid(50)))
	post(strings.ReplaceAll(commentEdit(52, 50, `"deleted":true`), uid(30), uid(50)))
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "변경")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "editor")), 200)
	path := spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/comments"
	page := commentPageAt(t, h, thirdToken, path, 0)
	for _, e := range page.Events {
		if err := e.Post.Validate(); err != nil {
			t.Fatalf("invalid projected event: %+v (%v)", e, err)
		}
	}
	if len(page.Events) != 5 || !page.Events[0].Assignment || page.Events[0].Anchor.Segments[0].Quote != "이전 인용 비공개" ||
		page.Events[1].Assignment || len(page.Events[1].Mentions) != 1 || page.Events[1].Mentions[0] != a.UserID ||
		page.Events[2].Assignment {
		t.Fatalf("wrong assignment after edits: %+v", page)
	}
}
