package main

import (
	"encoding/json/v2"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"r6/server/internal/comments"
)

const agentRunsPath = prefix + "/agent-runs"

func editRequest(post string) string {
	return strings.TrimSuffix(post, "}") + `,"agentEdits":true}`
}

func editCall(operations string) string {
	return fmt.Sprintf(`{"choices":[{"finish_reason":"tool_calls","message":{"tool_calls":[
		{"id":"proposal","type":"function","function":{"name":"propose_edits","arguments":%q}}]}}]}`,
		`{"operations":[`+operations+`]}`)
}

func reviewActivity(t *testing.T, h *server, token string) comments.Activity {
	t.Helper()
	raw := expect(t, requestAs(h, token, "GET", agentRunsPath+"?document="+uid(10)+"&thread="+uid(30), ""), 200)
	var page comments.Activity
	if json.Unmarshal([]byte(raw), &page, json.RejectUnknownMembers(true)) != nil || page.Runs == nil {
		t.Fatal("invalid activity", raw)
	}
	return page
}

func pendingEdit(t *testing.T, h *server, token string) comments.Proposal {
	t.Helper()
	processAgent(t, h)
	page := reviewActivity(t, h, token)
	if len(page.Runs) != 0 || len(page.Proposals) != 1 {
		t.Fatalf("expected a private preview, got %+v", page)
	}
	p := page.Proposals[0]
	if !uuid.MatchString(p.ID) || !uuid.MatchString(p.AgentID) || !uuid.MatchString(p.Base) ||
		p.Preview == "" || p.Data != nil {
		t.Fatal("bad preview", p)
	}
	return p
}

func TestAgentAppliesSelectionAndFilesOnce(t *testing.T) {
	h, a := mentionFixture(t)
	guest := login(t, h, "c", thirdToken)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "editor")), 200)
	alias := spaces + "/" + guestWorkspace(t, h, thirdToken).ID
	post := editRequest(agentQuestion(a, false))
	for range 2 {
		expect(t, requestAs(h, otherToken, "POST", commentsPath, post), 200)
	}
	const file = "회의 준비\n두 번째 줄\n"
	const edits = `{"kind":"update","target":"s1","text":"변경"},
		{"kind":"insert","relativeTo":"s1","position":"child","ref":"n1","text":"계획"},
		{"kind":"insert","relativeTo":"n1","position":"child","text":"담당자"},
		{"kind":"create_document","name":"새 회의록","text":"안건\n\t작업\n결론"},
		{"kind":"create_file","name":"초안.txt","text":"회의 준비\n두 번째 줄\n"}`
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		if strings.Contains(raw, "바깥말") || strings.Contains(raw, "다른 행") {
			t.Fatal("unselected data in model input")
		}
		return editCall(edits)
	})
	p := pendingEdit(t, h, otherToken)
	if p.Destructive || p.Base != uid(1) || p.MessageID != uid(30) || p.AgentID != a.ID ||
		!strings.Contains(p.Preview, "선택") || !strings.Contains(p.Preview, "변경") ||
		!strings.Contains(p.Preview, "초안.txt") || !strings.Contains(p.Preview, "담당자") {
		t.Fatal(p)
	}
	decision := agentRunsPath + "/" + p.ID
	if other := reviewActivity(t, h, testToken); len(other.Proposals) != 0 {
		t.Fatal("owner saw another member's private preview")
	}
	expect(t, call(h, "POST", decision+"/apply", ""), 409)
	expect(t, call(h, "POST", decision+"/reject", ""), 409)
	expect(t, requestAs(h, thirdToken, "POST", alias+"/agent-runs/"+p.ID+"/apply", ""), 404)
	expect(t, requestAs(h, otherToken, "POST", decision+"/apply", `{"changes":[]}`), 400)
	expect(t, requestAs(h, otherToken, "GET", prefix+"/assets/"+checksum(file), ""), 404)
	if len(events(t, h, 1).Events) != 0 || len(commentPage(t, h, testToken, 1).Events) != 0 ||
		strings.Contains(expect(t, call(h, "GET", prefix+"/entries", ""), 200), "새 회의록") {
		t.Fatal("preview modified the workspace")
	}

	// Reopen before approval. No model call or in-memory state is needed.
	h = serve(t, filepath.Dir(h.root))
	remote := newMemoryObjects()
	h.objects = remote
	remote.unavailable = true
	expect(t, requestAs(h, otherToken, "POST", decision+"/apply", ""), 503)
	expect(t, requestAs(h, otherToken, "GET", prefix+"/assets/"+checksum(file), ""), 404)
	remote.unavailable = false
	expect(t, requestAs(h, otherToken, "POST", decision+"/apply", ""), 204)
	if string(remote.data[workspaceKey(ws, checksum(file))]) != file {
		t.Fatal("missing agent object")
	}
	expect(t, requestAs(h, otherToken, "POST", decision+"/apply", ""), 409)
	expect(t, requestAs(h, otherToken, "POST", decision+"/reject", ""), 409)
	processAgent(t, h)
	batch := events(t, h, 1)
	if len(batch.Events) != 1 || batch.Events[0].Digest != checksum(batch.Events[0].Payload) {
		t.Fatal("wrong sync log", batch)
	}
	op, err := parse([]byte(batch.Events[0].Payload), ws)
	if err != nil || op.ID != p.ID || len(op.Changes) != 3 || len(op.Assets) != 1 || op.Assets[0].Hash != checksum(file) {
		t.Fatal("invalid sync operation", err, op)
	}
	doc, sibling, edit := op.Changes[0], op.Changes[1], op.Changes[2]
	if doc.Kind != "document" || doc.Base != nil || len(doc.Rows) != 3 ||
		doc.Rows[1].Parent == nil || *doc.Rows[1].Parent != doc.Rows[0].ID || doc.Rows[2].Parent != nil ||
		sibling.Kind != "file" || sibling.Asset == nil || *sibling.Asset != checksum(file) ||
		edit.ID != uid(10) || edit.Base == nil || *edit.Base != uid(1) || len(edit.Rows) != 3 ||
		edit.Rows[0].ID != uid(20) || !strings.Contains(string(edit.Rows[0].Content), "변경 바깥말") ||
		edit.Rows[0].CRDT == nil || edit.Rows[2].Parent == nil || *edit.Rows[2].Parent != edit.Rows[1].ID {
		t.Fatal("wrong edit or tree", op.Changes)
	}
	if got := expect(t, call(h, "GET", prefix+"/assets/"+checksum(file), ""), 200); got != file {
		t.Fatalf("wrong file %q", got)
	}
	replies := commentPage(t, h, testToken, 1).Events
	if len(replies) != 1 || !replies[0].IsAgent || replies[0].ID != p.ID || replies[0].AuthorID != a.ID ||
		len(reviewActivity(t, h, otherToken).Proposals) != 0 {
		t.Fatal("missing completion receipt", replies)
	}
	projected := expect(t, requestAs(h, thirdToken, "GET", alias+"/changes?after=1", ""), 200)
	reply := expect(t, requestAs(h, thirdToken, "GET", alias+"/comments?after=1", ""), 200)
	if !strings.Contains(projected, "변경 바깥말") || !strings.Contains(reply, "승인") {
		t.Fatal("shared document missed the approved edit", projected, reply)
	}
	for _, hidden := range []string{"초안.txt", "회의 준비", "새 회의록", checksum(file), sibling.ID, doc.ID} {
		if strings.Contains(projected+reply, hidden) {
			t.Fatal("private data in document projection", hidden)
		}
	}
	expect(t, requestAs(h, thirdToken, "GET", alias+"/assets/"+checksum(file), ""), 404)
}

func TestAgentReadMoveAndDeleteBranch(t *testing.T) {
	h, a := mentionFixture(t)
	expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, true))), 200)
	var calls int
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		calls++
		if calls == 1 {
			resource := modelAgentInput(t, raw).Resources[0]
			return fmt.Sprintf(`{"choices":[{"message":{"tool_calls":[{"type":"function","id":"context","function":
				{"name":"read","arguments":%q}}]}}]}`, `{"link":"`+resource.Link+`"}`)
		}
		if !strings.Contains(raw, "다른 행") {
			t.Fatal("missing read result")
		}
		return editCall(`{"kind":"insert","position":"before","relativeTo":"cursor","text":"남길 행","ref":"n1"},
			{"kind":"move","target":"r1","position":"child","relativeTo":"cursor"},
			{"kind":"delete","target":"cursor"}`)
	})
	p := pendingEdit(t, h, testToken)
	if !p.Destructive || !strings.Contains(p.Preview, "총 2행") || !strings.Contains(p.Preview, "다른 행") || calls != 2 {
		t.Fatal("missing branch impact", p)
	}
	expect(t, call(h, "POST", agentRunsPath+"/"+p.ID+"/apply", ""), 204)
	log := events(t, h, 1).Events
	if len(log) != 1 {
		t.Fatal(log)
	}
	op, err := parse([]byte(log[0].Payload), ws)
	if err != nil || len(op.Changes) != 1 || len(op.Changes[0].Removed) != 2 || len(op.Changes[0].Rows) != 1 ||
		!strings.Contains(string(op.Changes[0].Rows[0].Content), "남길 행") || len(op.Assets) != 0 {
		t.Fatal("unexpected branch result", err, op)
	}
}

func TestAgentReplyEditsCurrentOutline(t *testing.T) {
	h, a := mentionFixture(t)
	expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, true))), 200)
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		return editCall(`{"kind":"insert","position":"child","relativeTo":"cursor","text":"검수 초안"}`)
	})
	first := pendingEdit(t, h, testToken)
	expect(t, call(h, "POST", agentRunsPath+"/"+first.ID+"/apply", ""), 204)
	send := func(id int, prompt string) {
		t.Helper()
		post := mentionPost(response(id, fmt.Sprintf(`"body":%q`, "@편집자 "+prompt)), a)
		expect(t, call(h, "POST", commentsPath, editRequest(post)), 200)
	}
	send(31, "방금 만든 하위 행을 최종 검수로 바꿔 줘")
	var reads int
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		if reads == 0 {
			input := modelAgentInput(t, raw)
			if len(input.History) != 2 || !strings.Contains(input.History[1].Body, "승인") || len(input.Resources) < 2 {
				t.Fatal("missing thread context", input)
			}
			reads++
			return fmt.Sprintf(`{"choices":[{"message":{"tool_calls":[{"type":"function","id":"branch","function":
				{"name":"read","arguments":%q}}]}}]}`, `{"link":"`+input.Resources[1].Link+`"}`)
		}
		if !strings.Contains(raw, "검수 초안") || strings.Contains(raw, "다른 행") {
			t.Fatal("read did not use the approved branch")
		}
		return editCall(`{"kind":"update","target":"r1","text":"최종 검수"}`)
	})
	second := pendingEdit(t, h, testToken)
	if second.MessageID != uid(31) || second.Base != first.ID || !strings.Contains(second.Preview, "검수 초안") {
		t.Fatal("proposal not bound to follow-up", second)
	}
	expect(t, call(h, "POST", agentRunsPath+"/"+second.ID+"/apply", ""), 204)
	batch := events(t, h, 2)
	if len(batch.Events) != 1 || !strings.Contains(batch.Events[0].Payload, "최종 검수") {
		t.Fatal("follow-up edit lost", batch)
	}
	send(32, "설명만 해 줘")
	h.agentModels.HTTP.Transport = replyModel(func(string) string { return modelReply })
	processAgent(t, h)
	messages := commentPage(t, h, testToken, 4).Events
	if len(messages) != 2 || messages[1].Body != "답변 @편집자" || !messages[1].IsAgent ||
		len(events(t, h, 3).Events) != 0 || len(reviewActivity(t, h, testToken).Proposals) != 0 {
		t.Fatal("question did not produce a plain answer", messages)
	}
}
