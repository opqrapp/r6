package main

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestAgentStartsEmptyDocument(t *testing.T) {
	h, a := mentionFixture(t)
	post := editRequest(agentQuestion(a, true))
	post = strings.Replace(post, `"withoutSelection":true`, `"withoutSelection":true,"emptyRow":true`, 1)
	post = strings.Replace(post, `"quote":"선택"`, `"quote":"빈 행"`, 1)
	for _, invalid := range []string{
		strings.Replace(post, `"withoutSelection":true`, `"withoutSelection":false`, 1),
		strings.Replace(post, `"start":0`, `"start":1`, 1),
		strings.Replace(post, `"quote":"빈 행"`, `"quote":""`, 1),
		strings.Replace(post, `"quote":"빈 행"`, `"quote":"실제 본문"`, 1),
		strings.Replace(post, `"quote":"빈 행"`, `"quote":"빈 행","prefix":"문맥"`, 1),
	} {
		expect(t, call(h, "POST", commentsPath, invalid), 400)
	}
	expect(t, call(h, "POST", commentsPath, post), 409)
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "빈 행"), 21))), 200)
	expect(t, call(h, "POST", commentsPath, post), 409)
	expect(t, call(h, "POST", changes, op(3, document(10, 2, line(20, 0, "")))), 200)
	expect(t, call(h, "POST", commentsPath, post), 200)
	guest := login(t, h, "c", thirdToken)
	invite := func() string {
		t.Helper()
		expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
		return spaces + "/" + guestWorkspace(t, h, thirdToken).ID + "/comments"
	}
	before := commentPageAt(t, h, thirdToken, invite(), 0)
	if len(before.Events) != 1 || before.Events[0].Anchor == nil || !before.Events[0].Anchor.EmptyRow ||
		before.Events[0].Anchor.Segments[0].RowID != uid(20) || before.Events[0].Validate() != nil {
		t.Fatal("missing empty row projection", before)
	}
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		if strings.Contains(raw, "빈 행") || !strings.Contains(raw, "propose_edits") {
			t.Fatal("display label sent as source text or tool unavailable")
		}
		return editCall(`{"kind":"update","target":"cursor","text":"주간 계획"},
			{"kind":"insert","position":"child","relativeTo":"cursor","text":"자료 정리"}`)
	})
	p := pendingEdit(t, h, testToken)
	expect(t, call(h, "POST", agentRunsPath+"/"+p.ID+"/apply", ""), 204)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	rows, err := snapshotRows(t.Context(), db, uid(10))
	if err != nil || len(rows) != 2 || rows[1].Parent == nil || *rows[1].Parent != uid(20) ||
		!strings.Contains(string(rows[0].Content), "주간 계획") {
		t.Fatal("empty document did not receive outline", rows, err)
	}
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+guest.UserID, ""), 200)
	after := commentPageAt(t, h, thirdToken, invite(), 0)
	if len(after.Events) != 2 || after.Events[0].Anchor.EmptyRow ||
		after.Events[0].Anchor.Segments[0].Quote != "이전 인용 비공개" || after.Events[0].Validate() != nil {
		t.Fatal("invalid hidden empty-row placeholder", after)
	}
}
