// Only the collaboration demo overlays this file onto internal/agents/endpoint.go.
// Keep the real agent queue and chat protocol, with no network transport or fallback.
package agents

import (
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http"
	"strings"
)

const demoURL = "https://demo.invalid/v1"

func BaseURL(raw string) string {
	if strings.TrimSuffix(raw, "/") == demoURL {
		return demoURL
	}
	return ""
}

func newHTTPClient() *http.Client {
	return &http.Client{Transport: demoEndpoint{}}
}

type demoEndpoint struct{}

func (demoEndpoint) RoundTrip(r *http.Request) (*http.Response, error) {
	defer r.Body.Close()
	if r.Method != http.MethodPost || r.URL.String() != demoURL+"/chat/completions" {
		return nil, ErrModel
	}
	var chat conversation
	if err := json.UnmarshalRead(io.LimitReader(r.Body, 1<<20), &chat); err != nil || len(chat.Messages) == 0 {
		return nil, ErrModel
	}
	var answer string
	switch chat.Model {
	case "demo-planner":
		answer = "월요일에 담당자와 목표를 정하고, 수요일에 첫 결과를 공유한 뒤 금요일에 피드백을 반영해 보세요."
	case "demo-editor":
		answer = "처음 쓰는 사람에게는 첫 행동을 안내해 보세요. “첫 항목을 적어 보세요. @로 동료에게 일을 맡길 수 있어요.”"
	case "demo-reviewer":
		answer = "처음 보는 사람이 다음 행동을 바로 찾을 수 있는지, 작업을 마쳤다는 걸 어떻게 알 수 있는지 확인해 보세요."
	default:
		return nil, ErrModel
	}
	title := demoTitle(chat.Messages[len(chat.Messages)-1].Content)
	raw, err := json.Marshal(message{Role: "assistant", Content: title + "\n" + answer})
	if err != nil {
		return nil, err
	}
	body := `{"choices":[{"message":` + string(raw) + `}]}`
	return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader(body))}, nil
}

func demoTitle(input string) string {
	var context struct {
		Selection    string `json:"selection"`
		SelectedRows []struct {
			Text string `json:"text"`
		} `json:"selectedRows"`
	}
	// The private connection test sends plain text instead of a selection.
	if json.Unmarshal([]byte(input), &context) != nil {
		return "데모 답변"
	}
	text := context.Selection
	if len(context.SelectedRows) > 0 {
		text = context.SelectedRows[0].Text
	}
	if text = strings.Join(strings.Fields(text), " "); text == "" {
		return "데모 답변"
	}
	return fmt.Sprintf("데모 답변 · %.48s", text)
}
