package agents

import (
	"bytes"
	"context"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"
	"unicode"

	"r6/server/internal/catalog"
)

const (
	maxResponse = 256 << 10
	// Escaping can double 64 KiB of selection, history and request text.
	// Allow 16 KiB more for JSON fields, author names and segment separators.
	maxInput    = (128 + 16) << 10
	maxToolText = 128 << 10
	maxCalls    = 3
	readTool    = `{"type":"function","function":{
		"name":"read",
		"description":"Read a linked section or text file using an exact link from resources.",
		"parameters":{"type":"object","properties":{"link":{"type":"string"}},"required":["link"],"additionalProperties":false}
	}}`
)

var errRejectedRequest = errors.New("model rejected request")

type call struct {
	ID       string `json:"id"`
	Type     string `json:"type"`
	Function struct {
		Name      string `json:"name"`
		Arguments string `json:"arguments"`
	} `json:"function"`
}

type message struct {
	Role    string `json:"role"`
	Content string `json:"content"`
	Calls   []call `json:"tool_calls,omitempty"`
	ForCall string `json:"tool_call_id,omitempty"`
}

type conversation struct {
	Model    string           `json:"model"`
	Messages []message        `json:"messages"`
	Tools    []jsontext.Value `json:"tools,omitempty"`
}

type Tools struct {
	Read    func(string) (string, error)
	Propose func([]Edit) error
}

func newConversation(a catalog.Agent, input string, editing bool) conversation {
	chat := conversation{Model: a.Model}
	prompt := a.Prompt
	if editing {
		prompt = strings.TrimSpace(prompt + "\n\n" + editPrompt)
	}
	if prompt != "" {
		chat.Messages = append(chat.Messages, message{Role: "system", Content: prompt})
	}
	chat.Messages = append(chat.Messages, message{Role: "user", Content: input})
	return chat
}

// The optional callbacks are scoped to this request. A proposal terminates
// the conversation without sending a preview or an approval to the model.
func (c *Client) Reply(ctx context.Context, org string, a catalog.Agent, sealed []byte, input string,
	tools Tools, check func() error) (string, error) {
	if len(input) > maxInput || a.BaseURL == "" || BaseURL(a.BaseURL) != a.BaseURL {
		return "", ErrModel
	}
	token, err := c.token(org, a.ID, a.BaseURL, sealed)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(ctx, 90*time.Second)
	defer cancel()
	chat := newConversation(a, input, tools.Propose != nil)
	seen := make(map[string]bool)
	for turn := 0; turn <= maxCalls; turn++ {
		chat.Tools = nil
		if tools.Read != nil && len(seen) < maxCalls {
			chat.Tools = append(chat.Tools, jsontext.Value(readTool))
		}
		if tools.Propose != nil {
			chat.Tools = append(chat.Tools, jsontext.Value(editTool))
		}
		if err := check(); err != nil {
			return "", err
		}
		m, err := c.request(ctx, a.BaseURL, token, chat)
		if errors.Is(err, errRejectedRequest) {
			// Older selection-only providers may not support function calls.
			// Never repeat a successful, timed-out or ambiguous request.
			if turn == 0 && tools.Propose != nil && tools.Read == nil {
				tools.Propose = nil
				chat = newConversation(a, input, false)
				continue
			}
			return "", ErrModel
		}
		if err != nil {
			return "", err
		}
		if len(m.Calls) == 0 {
			text := strings.TrimSpace(m.Content)
			if text == "" || len(text) > 16<<10 || strings.Contains(text, token) || strings.IndexFunc(text, invalidControl) >= 0 {
				return "", ErrModel
			}
			return text, nil
		}
		for _, item := range m.Calls {
			if item.Function.Name == "propose_edits" {
				if tools.Propose == nil || ctx.Err() != nil {
					return "", ErrModel
				}
				edits, err := proposal(m, seen, token)
				if err != nil {
					return "", err
				}
				return "", tools.Propose(edits)
			}
		}
		if err := chat.read(ctx, m, seen, tools.Read); err != nil {
			return "", err
		}
	}
	return "", ErrModel
}

func invalidControl(r rune) bool {
	return unicode.IsControl(r) && r != '\t' && r != '\n'
}

func (chat *conversation) read(ctx context.Context, m message, seen map[string]bool, read func(string) (string, error)) error {
	if read == nil || len(m.Calls) > maxCalls-len(seen) || len(m.Content) > 16<<10 {
		return ErrModel
	}
	chat.Messages = append(chat.Messages, m)
	for _, item := range m.Calls {
		var args struct {
			Link string `json:"link"`
		}
		if ctx.Err() != nil || item.ID == "" || len(item.ID) > 256 || seen[item.ID] ||
			item.Type != "function" || item.Function.Name != "read" || len(item.Function.Arguments) > 4096 ||
			json.Unmarshal([]byte(item.Function.Arguments), &args, json.RejectUnknownMembers(true)) != nil ||
			args.Link == "" || len(args.Link) > 1024 {
			return ErrModel
		}
		seen[item.ID] = true
		text, err := read(args.Link)
		if err != nil || len(text) > maxToolText {
			return ErrModel
		}
		chat.Messages = append(chat.Messages, message{Role: "tool", ForCall: item.ID, Content: text})
	}
	return nil
}

func (c *Client) request(ctx context.Context, base, token string, chat conversation) (message, error) {
	payload, err := json.Marshal(chat)
	if err != nil {
		return message{}, ErrModel
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/chat/completions", bytes.NewReader(payload))
	if err != nil {
		return message{}, ErrModel
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	response, err := c.HTTP.Do(req)
	if err != nil {
		return message{}, ErrModel
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusBadRequest || response.StatusCode == http.StatusUnprocessableEntity {
		return message{}, errRejectedRequest
	}
	if response.StatusCode != http.StatusOK {
		return message{}, ErrModel
	}
	body, err := io.ReadAll(io.LimitReader(response.Body, maxResponse+1))
	var result struct {
		Choices []struct {
			Message message `json:"message"`
			Finish  string  `json:"finish_reason"`
		} `json:"choices"`
	}
	if err != nil || len(body) > maxResponse || json.Unmarshal(body, &result) != nil || len(result.Choices) != 1 {
		return message{}, ErrModel
	}
	choice := result.Choices[0]
	if choice.Finish != "" && choice.Finish != "stop" && choice.Finish != "tool_calls" {
		return message{}, ErrModel
	}
	// Echo only the assistant fields in the next tool turn.
	m := choice.Message
	m.Role, m.ForCall = "assistant", ""
	return m, nil
}
