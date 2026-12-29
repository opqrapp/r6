package agents

import (
	"encoding/json/v2"
	"errors"
	"fmt"
	"io"
	"net/http"
	"slices"
	"strings"
	"testing"
)

func proposalCall(id, args string) string {
	return fmt.Sprintf(`{"id":%q,"type":"function","function":{"name":"propose_edits","arguments":%q}}`, id, args)
}

func TestProposalEndsConversationAfterThreeReads(t *testing.T) {
	const args = `{"operations":[
		{"kind":"insert","position":"child","relativeTo":"cursor","ref":"n1","text":"회의"},
		{"kind":"update","target":"r1","text":"오늘"},
		{"kind":"move","position":"before","relativeTo":"r1","target":"n1"},
		{"kind":"delete","target":"r2"},
		{"kind":"create_document","name":"회의록","text":"첫 행\n\t하위"},
		{"kind":"create_file","name":"자료.txt","text":""},
		{"kind":"update_file","target":"r6://item/file","text":"바뀐 내용\n"}
	]}`
	turns, checks, reads, proposals := 0, 0, 0, 0
	c, a, sealed := testClient(t, func(chat conversation) string {
		turns++
		if !strings.HasPrefix(chat.Messages[0].Content, "Use the document.") ||
			!strings.Contains(chat.Messages[0].Content, editPrompt) || chat.Messages[1].Content != "question" ||
			len(chat.Tools) == 0 || !strings.Contains(string(chat.Tools[len(chat.Tools)-1]), `"name":"propose_edits"`) {
			t.Fatal("missing organization prompt, question or edit tool")
		}
		if turns <= maxCalls {
			if len(chat.Tools) != 2 || !strings.Contains(string(chat.Tools[0]), `"name":"read"`) {
				t.Fatal("read tool missing too early")
			}
			return `{"tool_calls":[` + toolCall(fmt.Sprint(turns)) + `]}`
		}
		if len(chat.Tools) != 1 {
			t.Fatal("read tool exposed after budget")
		}
		return `{"content":"이미 변경했습니다","tool_calls":[` + proposalCall("final", args) + `]}`
	})
	var got []Edit
	tools := Tools{
		Read:    func(link string) (string, error) { reads++; return "자료", nil },
		Propose: func(edits []Edit) error { proposals++; got = edits; return nil },
	}
	reply, err := c.Reply(t.Context(), "org", a, sealed, "question", tools, func() error { checks++; return nil })
	var want struct {
		Operations []Edit `json:"operations"`
	}
	if err := json.Unmarshal([]byte(args), &want); err != nil {
		t.Fatal(err)
	}
	if err != nil || reply != "" || turns != 4 || checks != 4 || reads != 3 || proposals != 1 || !slices.Equal(got, want.Operations) {
		t.Fatalf("unexpected reply %q %v after %d turns, %d checks, %d reads, %d proposals: %+v", reply, err, turns, checks, reads, proposals, got)
	}
}

func TestProposalRequiresOneExplicitAuthorizedToolCall(t *testing.T) {
	const args = `{"operations":[{"kind":"delete","target":"s1"}]}`
	edit := proposalCall("x", args)
	for _, tc := range []struct {
		name, calls string
		enabled     bool
	}{
		{"not offered", edit, false},
		{"mixed", toolCall("a") + "," + edit, true},
		{"two proposals", edit + "," + proposalCall("y", args), true},
		{"missing ID", proposalCall("", args), true},
		{"wrong type", strings.Replace(edit, `"type":"function"`, `"type":"other"`, 1), true},
		{"unknown tool", strings.Replace(edit, "propose_edits", "save", 1), true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c, a, sealed := testClient(t, func(chat conversation) string {
				return `{"tool_calls":[` + tc.calls + `]}`
			})
			tools := Tools{Read: func(string) (string, error) { t.Fatal("unexpected read"); return "", nil }}
			if tc.enabled {
				tools.Propose = func([]Edit) error { t.Fatal("unexpected proposal"); return nil }
			}
			if _, err := c.Reply(t.Context(), "org", a, sealed, "question", tools, func() error { return nil }); !errors.Is(err, ErrModel) {
				t.Fatal(err)
			}
		})
	}
	c, a, sealed := testClient(t, func(chat conversation) string {
		if len(chat.Tools) != 1 || !strings.Contains(string(chat.Tools[0]), "propose_edits") {
			t.Fatal("selection has an unexpected tool")
		}
		return fmt.Sprintf(`{"content":%q}`, args)
	})
	tools := Tools{Propose: func([]Edit) error { t.Fatal("ordinary text interpreted as edits"); return nil }}
	if text, err := c.Reply(t.Context(), "org", a, sealed, "question", tools, func() error { return nil }); text != args || err != nil {
		t.Fatal(text, err)
	}
}

func TestProposalValidation(t *testing.T) {
	validate := func(args string) bool {
		var item call
		item.ID, item.Type = "call", "function"
		item.Function.Name, item.Function.Arguments = "propose_edits", args
		_, err := proposal(message{Calls: []call{item}}, nil, "private-test-key")
		return err == nil
	}
	change := func(s string) string { return `{"operations":[` + s + `]}` }
	for _, invalid := range []string{
		`{}`, `null`, `{"kind":"unknown"}`, `{"kind":"delete","target":"s1","extra":1}`,
		`{"kind":"delete","target":"s1","text":""}`, `{"kind":"delete","target":"s1","target":"s2"}`,
		`{"kind":"delete","Target":"s1"}`, `{"kind":"update","target":"s1","text":null}`,
		`{"kind":"update","target":"s1","text":"\n"}`, `{"kind":"update","target":"s1","text":"a\nb"}`,
		`{"kind":"update","ref":"s1","text":"수정"}`, `{"kind":"update","target":"s1","ref":"s2","text":"수정"}`,
		`{"kind":"move","target":"s1","position":"over","relativeTo":"s2"}`,
		`{"kind":"insert","text":"x","position":"after","relativeTo":"s1","ref":"n65"}`,
		`{"kind":"insert","text":"x","position":"after","relativeTo":"s1","ref":"cursor"}`,
		`{"kind":"insert","text":"x","position":"after"}`, `{"kind":"delete","target":null}`,
		`{"kind":"create_file","name":"../a","text":"x"}`, `{"kind":"create_file","name":"a"}`,
		`{"kind":"create_file","name":"a","text":"x\u2028승인"}`,
		`{"kind":"update_file","target":"link","text":"\u202e뒤집기"}`,
		`{"kind":"create_document","name":"a","text":"\u0000"}`, `{"kind":"update_file","target":"link","text":""}`,
		`{"kind":"create_document","name":"private-test-key","text":"x"}`,
		`{"kind":"create_file","name":"file","text":"\u0070rivate-test-key"}`,
	} {
		if validate(change(invalid)) {
			t.Errorf("unexpected edit %s", invalid)
		}
	}
	one := `{"kind":"create_document","name":"a","text":""}`
	batch := change(strings.Repeat(one+",", maxEdits-1) + one)
	if !validate(batch) || validate(change(strings.Repeat(one+",", maxEdits)+one)) ||
		validate(`{"operations":[]}`) || validate(`{"operations":[`+one+`],"apply":true}`) {
		t.Error("wrong operation bounds or envelope")
	}
	padded := batch + strings.Repeat(" ", maxEditBytes-len(batch))
	if !validate(padded) || validate(padded+" ") {
		t.Error("wrong byte bound")
	}
}

func TestSelectionOnlyProviderRejectsTools(t *testing.T) {
	for _, tc := range []struct {
		status        int
		read, revoked bool
		wantCalls     int
	}{
		{400, false, false, 2}, {422, false, false, 2},
		{400, true, false, 1}, {422, false, true, 1},
		{429, false, false, 1}, {503, false, false, 1},
	} {
		t.Run(fmt.Sprint(tc), func(t *testing.T) {
			c, a, sealed := testClient(t, func(chat conversation) string {
				if len(chat.Tools) != 0 || chat.Messages[0].Content != "Use the document." {
					t.Fatal("fallback retained edit tool or instructions")
				}
				return `{"content":"답변"}`
			})
			calls, checks := 0, 0
			next := c.HTTP.Transport
			c.HTTP.Transport = transport(func(req *http.Request) (*http.Response, error) {
				calls++
				if calls == 1 {
					req.Body.Close()
					return &http.Response{StatusCode: tc.status, Body: io.NopCloser(strings.NewReader(""))}, nil
				}
				return next.RoundTrip(req)
			})
			tools := Tools{Propose: func([]Edit) error { t.Fatal("unexpected proposal"); return nil }}
			if tc.read {
				tools.Read = func(string) (string, error) { t.Fatal("unexpected read"); return "", nil }
			}
			text, err := c.Reply(t.Context(), "org", a, sealed, "question", tools, func() error {
				checks++
				if checks == 2 && tc.revoked {
					return errors.ErrUnsupported
				}
				return nil
			})
			if calls != tc.wantCalls || (tc.wantCalls == 2 && (err != nil || text != "답변" || checks != 2)) ||
				tc.wantCalls == 1 && err == nil || tc.revoked && !errors.Is(err, errors.ErrUnsupported) {
				t.Fatal(calls, checks, text, err)
			}
		})
	}
}
