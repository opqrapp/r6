package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
	"unicode"

	"r6/server/internal/agents"
	"r6/server/internal/canonical"
	"r6/server/internal/catalog"
)

func (s *server) availableAgents(ctx context.Context, actor, org string) ([]catalog.Agent, error) {
	list, err := s.catalog.Agents(ctx, actor, org, true)
	if errors.Is(err, sql.ErrNoRows) || errors.Is(err, catalog.ErrReadOnly) {
		return nil, nil
	}
	return list, err
}

func (s *server) organizationAgents(w http.ResponseWriter, r *http.Request) {
	org, id := r.PathValue("organization"), r.PathValue("agent")
	if !uuid.MatchString(org) || id != "" && !uuid.MatchString(id) || r.Method != "DELETE" && r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	switch {
	case r.Method == "GET" || r.Method == "HEAD":
		if r.ContentLength != 0 {
			fault(w, errInvalid)
			return
		}
	case r.Method == "POST" && id != "":
		s.testAgent(w, r, org, id)
		return
	default:
		if !s.changeAgent(w, r, org, id) {
			return
		}
	}
	list, err := s.catalog.Agents(r.Context(), current(r), org, false)
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, struct {
		Agents []catalog.Agent `json:"agents"`
	}{list})
}

type agentEdit struct {
	Name     string `json:"name"`
	Revision string `json:"revision"`
	Token    string `json:"token"`
	catalog.AgentSettings
}

func readAgentRequest(w http.ResponseWriter, r *http.Request, dest any) error {
	// Allow for JSON escaping even when the prompt fills the 8 KiB limit.
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 100<<10))
	if err != nil {
		return err
	}
	if json.Unmarshal(data, dest, json.RejectUnknownMembers(true)) != nil {
		return errInvalid
	}
	return nil
}

func parseAgentEdit(w http.ResponseWriter, r *http.Request, id string) (catalog.Agent, string, error) {
	a := catalog.Agent{ID: id}
	if r.Method == "DELETE" {
		q, err := url.ParseQuery(r.URL.RawQuery)
		a.Revision = q.Get("revision")
		if err != nil || r.ContentLength != 0 || len(q) != 1 || len(q["revision"]) != 1 || !uuid.MatchString(a.Revision) {
			return a, "", errInvalid
		}
		return a, "", nil
	}
	var in agentEdit
	if err := readAgentRequest(w, r, &in); err != nil {
		return a, "", err
	}
	if len(in.Prompt) > 8192 {
		return a, "", errTooLarge
	}
	in.Name = canonical.NFC(strings.TrimSpace(in.Name))
	in.BaseURL = agents.BaseURL(in.BaseURL)
	in.Model = strings.TrimSpace(in.Model)
	in.Prompt = strings.TrimSpace(in.Prompt)
	if !validWorkspaceName(in.Name) || strings.ContainsAny(in.Name, "@:") || strings.HasPrefix(in.Name, ".") || len(in.Name) > 180 ||
		in.BaseURL == "" || in.Model == "" || len(in.Model) > 256 ||
		strings.IndexFunc(in.Model, func(r rune) bool { return unicode.IsSpace(r) || unicode.IsControl(r) }) >= 0 ||
		(id == "" && in.Revision != "") || (id != "" && !uuid.MatchString(in.Revision)) ||
		(id == "" || in.Token != "") && !agents.ValidToken(in.Token) {
		return a, "", errInvalid
	}
	a.Name, a.Revision, a.AgentSettings = in.Name, in.Revision, &in.AgentSettings
	return a, in.Token, nil
}

func (s *server) changeAgent(w http.ResponseWriter, r *http.Request, org, id string) bool {
	a, token, err := parseAgentEdit(w, r, id)
	if err != nil {
		fault(w, err)
		return false
	}
	var seal func(string) ([]byte, error)
	if token != "" {
		seal = func(id string) ([]byte, error) { return s.agentModels.Seal(org, id, a.BaseURL, token) }
	}
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return false
	}
	err = s.catalog.ChangeAgent(r.Context(), current(r), org, a, seal)
	s.workspaceWrites.Unlock()
	if err != nil {
		agentFault(w, err)
		return false
	}
	return true
}

func agentFault(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, agents.ErrKey):
		fail(w, http.StatusServiceUnavailable, agents.ErrKey.Error())
	case errors.Is(err, agents.ErrModel):
		fail(w, http.StatusBadGateway, agents.ErrModel.Error())
	case errors.Is(err, catalog.ErrAgentToken):
		fault(w, errInvalid)
	default:
		fault(w, err)
	}
}

func (s *server) testAgent(w http.ResponseWriter, r *http.Request, org, id string) {
	var in struct {
		Revision string `json:"revision"`
		Text     string `json:"text"`
	}
	if err := readAgentRequest(w, r, &in); err != nil {
		fault(w, err)
		return
	}
	if len(in.Text) > 8192 {
		fault(w, errTooLarge)
		return
	}
	if !uuid.MatchString(in.Revision) || strings.TrimSpace(in.Text) == "" {
		fault(w, errInvalid)
		return
	}
	if !s.limits.accept("agent-test:"+current(r), 12) {
		limited(w)
		return
	}
	if s.session(w, r) != current(r) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 18*time.Second)
	defer cancel()
	text, err := s.completeAgent(ctx, current(r), org, id, in.Revision, in.Text, nil, true)
	if err != nil {
		agentFault(w, err)
		return
	}
	if s.session(w, r) == current(r) {
		writeJSON(w, http.StatusOK, map[string]string{"text": text})
	}
}

func (s *server) completeAgent(ctx context.Context, actor, org, id, revision, input string,
	task *agentTask, adminOnly bool) (string, error) {
	load := func() (catalog.Agent, []byte, error) {
		return s.catalog.AgentForRun(ctx, actor, org, id, revision, adminOnly)
	}
	a, sealed, err := load()
	if err != nil {
		return "", err
	}
	var tools agents.Tools
	if task != nil && task.links != nil {
		tools.Read = func(link string) (string, error) { return task.read(ctx, link) }
	}
	if task != nil && task.targets != nil {
		tools.Propose = task.captureEdits
	}
	check := func() error {
		if task != nil {
			// Revocation cancels the run even if a document edit would allow a retry.
			if _, err := s.checkAgent(ctx, task.source, task.run); err != nil {
				return err
			}
			return task.current(ctx, task.db)
		}
		_, _, err := load()
		return err
	}
	text, replyErr := s.agentModels.Reply(ctx, org, a, sealed, input, tools, check)
	// A revoked request must stay cancelled even when the model also failed.
	if replyErr != nil && task == nil {
		return "", replyErr
	}
	if err := check(); err != nil {
		return "", err
	}
	return text, replyErr
}
