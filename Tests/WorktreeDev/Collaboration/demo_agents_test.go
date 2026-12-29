// Run from apps/server with go test -overlay=../../Tests/WorktreeDev/Collaboration/agents-overlay.json -run TestDemoAgents .
package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

func TestDemoAgents(t *testing.T) {
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", "")
	if agents.BaseURL("https://example.org/v1") != "" {
		t.Fatal("demo server accepted an external model endpoint")
	}
	for _, tc := range []struct{ name, model, answer string }{
		{"기획자", "demo-planner", "월요일"},
		{"에디터", "demo-editor", "첫 항목"},
		{"검토자", "demo-reviewer", "다음 행동"},
	} {
		t.Run(tc.model, func(t *testing.T) {
			dir := t.TempDir()
			h := serve(t, dir)
			client, err := agents.Open(dir, true)
			if err != nil {
				t.Fatal(err)
			}
			h.agentModels = client
			team := createTeam(t, h)
			sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
			const title = "첫 화면 시안 검토하기"
			expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, title)))), 200)
			path := organizationsPath + "/" + team.ID + "/agents"
			spec := fmt.Sprintf(`{"name":%q,"model":%q,"baseURL":"https://demo.invalid/v1","token":"demo-only-local-token"}`, tc.name, tc.model)
			agent := agentFromDirectory(t, expect(t, call(h, "POST", path, spec), 200))
			post := mentionPost(singleRowQuestion(30, 10, 20, title, "@"+tc.name+" 제안해 줘"), agent)
			if tc.model != "demo-reviewer" {
				post = strings.TrimSuffix(post, "}") + `,"agentEdits":true}`
			}
			defer h.startAgents()()
			expect(t, call(h, "POST", commentsPath, post), 200)
			raw := expect(t, call(h, "GET", commentsPath+"?wait=3&after=1", ""), 200)
			var page comments.Page
			if json.Unmarshal([]byte(raw), &page) != nil || len(page.Events) != 1 {
				t.Fatal("missing demo reply", raw)
			}
			reply := page.Events[0]
			if !reply.IsAgent || reply.AuthorID != agent.ID || reply.ThreadID != uid(30) ||
				!strings.Contains(reply.Body, "데모 답변 · "+title) || !strings.Contains(reply.Body, tc.answer) {
				t.Fatal("unexpected demo reply", reply)
			}
		})
	}
}
