package main

import (
	"encoding/json/v2"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"

	uuidlib "github.com/google/uuid"

	"r6/server/internal/catalog"
)

func (s *server) publication(r *http.Request) func(string) (bool, error) {
	return func(id string) (bool, error) {
		if !uuid.MatchString(id) {
			return false, errInvalid
		}
		return published(r.Context(), filepath.Join(s.root, id))
	}
}

func (s *server) defaultWorkspace(w http.ResponseWriter, r *http.Request) {
	if r.ContentLength != 0 || r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	// Waiting for a slot can outlive this session. Lookup may register a new space.
	s.workspaceWrites.RLock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.RUnlock()
		return
	}
	id, seed, err := s.catalog.PersonalWorkspace(r.Context(), current(r), s.localOnly, s.publication(r))
	s.workspaceWrites.RUnlock()
	if err != nil {
		fault(w, err)
		return
	}
	if seed {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
		r.SetPathValue("workspace", id)
		s.workspaceWrites.RLock()
		if !s.recheck(w, r) {
			s.workspaceWrites.RUnlock()
			return
		}
		err := s.seedPersonal(r, id)
		s.workspaceWrites.RUnlock()
		if err != nil {
			fault(w, err)
			return
		}
	}
	s.describe(w, r, id)
}

// Concurrent requests derive identical UUIDv5 identifiers from the workspace UUID.
// The existing receipt check then accepts concurrent seeds as one exact replay.
func (s *server) seedPersonal(r *http.Request, id string) error {
	namespace, err := uuidlib.Parse(id)
	if err != nil {
		return errInvalid
	}
	derive := func(name string) string { return strings.ToUpper(uuidlib.NewSHA1(namespace, []byte(name)).String()) }
	seed := true
	// Keep the outline in sync with WorkspaceStore.createWelcomeDocument.
	lines := []struct {
		parent int
		text   string
	}{
		{-1, "스페이서에 오신 것을 환영합니다."},
		{0, "떠오른 생각을 한 줄씩 적어 보세요. Return을 누르면 다음 항목이 생깁니다."},
		{0, "Tab으로 세부 내용을 넣고 Shift + Tab으로 한 단계 위로 옮길 수 있어요."},
		{-1, "이번 주에 해 보고 싶은 일"},
		{3, "아침에 동네 한 바퀴 걷기"},
		{3, "읽고 싶은 책 한 권 고르기"},
		{-1, "이 문서를 자유롭게 고쳐 보세요. 변경 내용은 자동으로 저장됩니다."},
	}
	rows := make([]row, len(lines))
	for i, line := range lines {
		text, err := json.Marshal(line.text)
		if err != nil {
			return err
		}
		rows[i] = row{
			ID:      derive("row" + strconv.Itoa(i)),
			Rank:    []byte(`"` + strconv.Itoa(i+1) + `"`),
			Content: []byte(`[{"type":"text","text":` + string(text) + `}]`),
		}
		if line.parent >= 0 {
			rows[i].Parent = &rows[line.parent].ID
		}
	}
	document := change{ID: derive("document"), Kind: "document", Name: "스페이서 소개", Rows: rows, Removed: []string{}}
	op := operation{Workspace: id, ID: derive("seed"), Seed: &seed, Changes: []change{document}, Assets: []asset{}}
	payload, err := json.Marshal(op)
	if err != nil {
		return err
	}
	_, err = s.appendChange(r, catalog.Workspace{ID: id, SourceID: id}, op, payload)
	return err
}
