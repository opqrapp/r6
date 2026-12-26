package main

import (
	"encoding/base64"
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

const directoryAgent = `{"name":"요약자","baseURL":"https://API.example.com/v1/","model":"my-model","prompt":"요약해줘","token":"private-test-key"}`

type directoryTransport func(*http.Request) (*http.Response, error)

func (f directoryTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func agentFromDirectory(t *testing.T, body string) catalog.Agent {
	t.Helper()
	var result struct {
		Agents []catalog.Agent `json:"agents"`
	}
	if err := json.Unmarshal([]byte(body), &result, json.RejectUnknownMembers(true)); err != nil ||
		len(result.Agents) != 1 || strings.Contains(body, "private-test-key") {
		t.Fatal("unexpected agent directory", err)
	}
	a := result.Agents[0]
	if !uuid.MatchString(a.ID) || !uuid.MatchString(a.Revision) {
		t.Fatal("missing agent identity")
	}
	return a
}

func TestOrganizationAgentAccessAndRevision(t *testing.T) {
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", base64.StdEncoding.EncodeToString(make([]byte, 32)))
	root := t.TempDir()
	h := serve(t, root)
	admin := login(t, h, "a", testToken)
	member := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	org := organizationsPath + "/" + team.ID
	path := org + "/agents"
	expect(t, call(h, "POST", organizationsPath+"/"+admin.PersonalOrganizationID+"/agents", directoryAgent), 403)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	expect(t, call(h, "PUT", org+"/members", `{"email":"b@example.invalid"}`), 200)
	expect(t, requestAs(h, otherToken, "POST", path, directoryAgent), 403)
	a := agentFromDirectory(t, expect(t, call(h, "POST", path, directoryAgent), 200))
	if a.AgentSettings == nil || a.BaseURL != "https://api.example.com/v1" || a.Model != "my-model" || a.Prompt != "요약해줘" {
		t.Fatal("administrator settings lost")
	}
	expect(t, call(h, "POST", path, directoryAgent), 409)
	var secret []byte
	if err := fixtureDB(t, h).QueryRow("SELECT sealed_token FROM organization_agents").Scan(&secret); err != nil ||
		strings.Contains(string(secret), "private-test-key") {
		t.Fatal("failed to protect credential", err)
	}
	h = serve(t, root)
	visible := agentFromDirectory(t, expect(t, requestAs(h, otherToken, "GET", path, ""), 200))
	if visible.AgentSettings != nil || visible.ID != a.ID || visible.Name != a.Name || visible.Revision != a.Revision {
		t.Fatal("member view exposed settings or lost identity")
	}
	if list, err := h.availableAgents(t.Context(), admin.UserID, team.ID); err != nil || len(list) != 1 || list[0] != visible {
		t.Fatal("mention exposed settings", err)
	}
	target := path + "/" + a.ID
	edit := fmt.Sprintf(`{"name":"기록자","model":"my-model","baseURL":"%s","revision":"%s"}`, a.BaseURL, a.Revision)
	expect(t, requestAs(h, otherToken, "PUT", target, edit), 403)
	expect(t, call(h, "PUT", target, strings.Replace(edit, "api.example", "other.example", 1)), 400)
	b := agentFromDirectory(t, expect(t, call(h, "PUT", target, edit), 200))
	if b.Revision == a.Revision || b.ID != a.ID || b.Name != "기록자" {
		t.Fatal("agent identity changed or revision not rotated")
	}
	expect(t, call(h, "PUT", target, edit), 409)
	expect(t, call(h, "DELETE", target+"?revision="+a.Revision, ""), 409)
	const response = `{"choices":[{"message":{"role":"assistant","content":"답변"}}]}`
	calls := 0
	h.agentModels.HTTP.Transport = directoryTransport(func(r *http.Request) (*http.Response, error) {
		calls++
		data, err := io.ReadAll(r.Body)
		if err != nil || r.Header.Get("Authorization") != "Bearer private-test-key" ||
			r.URL.String() != "https://api.example.com/v1/chat/completions" ||
			!strings.Contains(string(data), "비공개 질문") || strings.Contains(string(data), "tools") ||
			strings.Contains(string(data), "private-test-key") {
			t.Fatal("unexpected model request", err)
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(response))}, nil
	})
	test := fmt.Sprintf(`{"revision":"%s","text":"비공개 질문"}`, b.Revision)
	expect(t, requestAs(h, otherToken, "POST", target+"/test", test), 403)
	expect(t, call(h, "POST", target+"/test", strings.Replace(test, b.Revision, a.Revision, 1)), 409)
	if got := expect(t, call(h, "POST", target+"/test", test), 200); !strings.Contains(got, "답변") || calls != 1 {
		t.Fatal("test connection", got, calls)
	}
	expect(t, call(h, "DELETE", org+"/members/"+member.UserID, ""), 200)
	if list, err := h.availableAgents(t.Context(), member.UserID, team.ID); err != nil || len(list) != 0 {
		t.Fatal("former member can mention")
	}
	if _, err := h.completeAgent(t.Context(), member.UserID, team.ID, b.ID, b.Revision, "비공개 질문", nil, false); err == nil || calls != 1 {
		t.Fatal("former member spent model credentials")
	}
	if raw := expect(t, call(h, "DELETE", target+"?revision="+b.Revision, ""), 200); raw != `{"agents":[]}` {
		t.Fatal("empty directory", raw)
	}
	expect(t, call(h, "POST", path, directoryAgent), 200)
	expect(t, call(h, "DELETE", org, ""), 204)
	var n int
	if err := fixtureDB(t, h).QueryRow("SELECT count(*) FROM organization_agents").Scan(&n); err != nil || n != 0 {
		t.Fatal("organization left credentials behind", err)
	}
}

func TestOrganizationAgentValidationAndMissingKey(t *testing.T) {
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", "")
	h := serve(t, t.TempDir())
	path := organizationsPath + "/" + createTeam(t, h).ID + "/agents"
	expect(t, call(h, "POST", path, directoryAgent), 503)
	for _, pair := range [][2]string{
		{"요약자", "금지@문자"}, {"요약자", "a\u200bb"}, {"private-test-key", ""}, {"my-model", "bad model"},
		{"https://API.example.com", "https://127.0.0.1"}, {"https://API.example.com", "http://example.org"},
	} {
		expect(t, call(h, "POST", path, strings.Replace(directoryAgent, pair[0], pair[1], 1)), 400)
	}
	expect(t, call(h, "POST", path, strings.Replace(directoryAgent, "요약해줘", strings.Repeat("a", 8193), 1)), 413)
}
