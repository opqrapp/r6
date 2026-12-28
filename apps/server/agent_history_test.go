package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"
	"testing"
)

func modelAgentInput(t *testing.T, raw string) agentInput {
	t.Helper()
	var model struct {
		Messages []struct {
			Content string `json:"content"`
		} `json:"messages"`
	}
	var input agentInput
	if err := json.Unmarshal([]byte(raw), &model); err != nil || len(model.Messages) != 2 {
		t.Fatalf("invalid model request: %v", err)
	}
	if err := json.Unmarshal([]byte(model.Messages[1].Content), &input); err != nil {
		t.Fatal(err)
	}
	return input
}

func TestAgentHistoryLimits(t *testing.T) {
	const max = 16 << 10
	quote := strings.Repeat("\"", max)
	ask := "@편집자 "
	for _, tc := range []struct {
		name, selection, second, last, request string
	}{
		{"utf8", "선택", strings.Repeat("a", max-1), strings.Repeat("b", max), ask + "요약"},
		{"escaped", quote, quote, quote, ask + quote[len(ask):]},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h, a := mentionFixture(t)
			expect(t, call(h, "POST", commentsPath, singleRowQuestion(30, 10, 20, tc.selection, "첫 메시지")), 200)
			for n, body := range []string{tc.second, tc.last} {
				expect(t, call(h, "POST", commentsPath, response(31+n, fmt.Sprintf(`"body":%q`, body))), 200)
			}
			expect(t, call(h, "POST", commentsPath, mentionPost(response(33, fmt.Sprintf(`"body":%q`, tc.request)), a)), 200)
			h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
				input := modelAgentInput(t, raw)
				if input.Selection != tc.selection || input.Request != tc.request {
					t.Error("selection or request changed")
				}
				if len(input.History) != 2 || input.History[0].Body != tc.second || input.History[1].Body != tc.last {
					t.Errorf("got %d messages, want the last two", len(input.History))
				}
				return modelReply
			})
			processAgent(t, h)
			if got := commentPage(t, h, testToken, 4); len(got.Events) != 1 || !got.Events[0].IsAgent {
				t.Fatal("agent failed to answer")
			}
		})
	}
}
