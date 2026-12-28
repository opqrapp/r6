package agents

import (
	"encoding/json/v2"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

type transport func(*http.Request) (*http.Response, error)

func (f transport) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func testClient(t *testing.T, next func(conversation) string) (*Client, catalog.Agent, []byte) {
	t.Helper()
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", "")
	c, err := Open(t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	a := catalog.Agent{ID: "agent", AgentSettings: &catalog.AgentSettings{
		BaseURL: "https://example.org/v1", Model: "test", Prompt: "Use the document.",
	}}
	sealed, err := c.Seal("org", a.ID, a.BaseURL, "private-test-key")
	if err != nil {
		t.Fatal(err)
	}
	c.HTTP.Transport = transport(func(r *http.Request) (*http.Response, error) {
		defer r.Body.Close()
		var chat conversation
		if err := json.UnmarshalRead(r.Body, &chat); err != nil {
			t.Fatal(err)
		}
		result := `{"choices":[{"message":` + next(chat) + `}]}`
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(result))}, nil
	})
	return c, a, sealed
}

func toolCall(id string) string {
	return fmt.Sprintf(`{"id":%q,"type":"function","function":{"name":"read","arguments":"{\"link\":\"r6://item/%s\"}"}}`, id, id)
}

func TestReadToolMultipleCalls(t *testing.T) {
	turn, checks := 0, 0
	c, a, sealed := testClient(t, func(chat conversation) string {
		turn++
		if chat.Model != "test" || len(chat.Tools) == 0 || chat.Messages[0].Role != "system" ||
			chat.Messages[0].Content != "Use the document." || chat.Messages[1].Content != "question" {
			t.Fatal("missing instructions or tool")
		}
		if turn == 1 {
			return `{"role":"assistant","content":null,"tool_calls":[` + toolCall("a") + "," + toolCall("b") + "]}"
		}
		if len(chat.Messages) != 5 || len(chat.Messages[2].Calls) != 2 || chat.Messages[3].Role != "tool" ||
			chat.Messages[3].ForCall != "a" || chat.Messages[4].ForCall != "b" || chat.Messages[4].Content != "read r6://item/b" {
			t.Fatal("tool outputs did not match requests")
		}
		return `{"role":"assistant","content":"Done."}`
	})
	read := func(link string) (string, error) { return "read " + link, nil }
	text, err := c.Reply(t.Context(), "org", a, sealed, "question", Tools{Read: read}, func() error { checks++; return nil })
	if err != nil || text != "Done." || turn != 2 || checks != 2 {
		t.Fatal("expected two authorized requests", err, turn, checks)
	}
}

func TestReadToolBoundAndErrors(t *testing.T) {
	turn, reads := 0, 0
	c, a, sealed := testClient(t, func(chat conversation) string {
		turn++
		return `{"tool_calls":[` + toolCall(fmt.Sprint(turn)) + "]}"
	})
	check := func() error { return nil }
	read := func(link string) (string, error) { reads++; return "ok", nil }
	_, err := c.Reply(t.Context(), "org", a, sealed, "question", Tools{Read: read}, check)
	if !errors.Is(err, ErrModel) || turn != maxCalls+1 || reads != maxCalls {
		t.Fatal("unbounded loop", err, turn, reads)
	}
	for _, reply := range []string{
		`{"tool_calls":[` + toolCall("unavailable") + "]}",
		`{"content":"private-test-key"}`,
		`{"content":"   "}`,
		`{"content":"` + strings.Repeat("a", maxResponse) + `"}`,
	} {
		c, a, sealed = testClient(t, func(chat conversation) string {
			if len(chat.Tools) > 0 {
				t.Fatal("unexpected read tool")
			}
			return reply
		})
		if text, err := c.Reply(t.Context(), "org", a, sealed, "question", Tools{}, check); !errors.Is(err, ErrModel) || text != "" {
			t.Fatal("provider output was not rejected")
		}
	}
}
