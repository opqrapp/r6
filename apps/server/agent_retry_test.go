package main

import (
	"encoding/json/v2"
	"fmt"
	"testing"

	"r6/server/internal/comments"
)

func TestAgentRetryAfterSettingsChange(t *testing.T) {
	h, first := mentionFixture(t)
	me := login(t, h, "a", testToken)
	space, err := h.catalog.Workspace(t.Context(), me.UserID, ws)
	if err != nil {
		t.Fatal(err)
	}
	directory := organizationsPath + "/" + space.OrganizationID + "/agents"
	target := directory + "/" + first.ID
	runs := func() []comments.Run {
		t.Helper()
		body := expect(t, call(h, "GET", prefix+"/agent-runs?document="+uid(10)+"&thread="+uid(30), ""), 200)
		var reply struct {
			Runs []comments.Run `json:"runs"`
		}
		if err := json.Unmarshal([]byte(body), &reply); err != nil {
			t.Fatal(err)
		}
		return reply.Runs
	}
	fail := func(post string) string {
		t.Helper()
		expect(t, call(h, "POST", commentsPath, post), 200)
		h.agentModels.HTTP.Transport = replyModel(func(string) string { return "{}" })
		processAgent(t, h)
		list := runs()
		if len(list) != 1 || list[0].Status != "failed" {
			t.Fatalf("expected one retry, got %v", list)
		}
		return prefix + "/agent-runs/" + list[0].ID + "/retry"
	}
	stale := func(retry string) {
		t.Helper()
		if len(runs()) != 0 {
			t.Error("stale retry still listed")
		}
		expect(t, call(h, "POST", retry, ""), 409)
		h.agentModels.HTTP.Transport = replyModel(func(string) string { t.Fatal("stale request retried"); return "" })
		processAgent(t, h)
	}
	retry := fail(agentQuestion(first, false))
	edit := fmt.Sprintf(`{"name":"편집자","model":"another","baseURL":%q,"revision":%q}`, first.BaseURL, first.Revision)
	next := agentFromDirectory(t, expect(t, call(h, "PUT", target, edit), 200))
	stale(retry)

	retry = fail(mentionPost(response(31, `"body":"@편집자 새 설정"`), next))
	expect(t, call(h, "POST", retry, ""), 204)
	h.agentModels.HTTP.Transport = replyModel(func(string) string { return modelReply })
	processAgent(t, h)
	events := commentPage(t, h, testToken, 2).Events
	if len(events) != 1 || !events[0].IsAgent || events[0].AuthorID != next.ID {
		t.Fatal("valid retry lost")
	}

	retry = fail(mentionPost(response(32, `"body":"@편집자 재확인"`), next))
	expect(t, call(h, "DELETE", target+"?revision="+next.Revision, ""), 200)
	stale(retry)
}
