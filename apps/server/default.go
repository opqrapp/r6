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
	if seed && !s.publishStarter(w, r, id, false) {
		return
	}
	// Look up the original registration even on retries after a partial seed.
	company, err := s.catalog.StarterCompany(r.Context(), current(r), id)
	if err != nil {
		fault(w, err)
		return
	}
	if company != "" && !s.localOnly {
		ready, err := s.publication(r)(company)
		if err != nil {
			fault(w, err)
			return
		}
		if !ready && !s.publishStarter(w, r, company, true) {
			return
		}
	}
	s.describe(w, r, id, company)
}

func (s *server) publishStarter(w http.ResponseWriter, r *http.Request, id string, company bool) bool {
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	r.SetPathValue("workspace", id)
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	if !s.recheck(w, r) {
		return false
	}
	if err := s.seedStarter(r, id, company); err != nil {
		fault(w, err)
		return false
	}
	return true
}

// Concurrent requests derive identical UUIDv5 identifiers from the workspace UUID.
// The existing receipt check then accepts concurrent seeds as one exact replay.
func (s *server) seedStarter(r *http.Request, id string, company bool) error {
	namespace, err := uuidlib.Parse(id)
	if err != nil {
		return errInvalid
	}
	derive := func(name string) string { return strings.ToUpper(uuidlib.NewSHA1(namespace, []byte(name)).String()) }
	seed := true
	notes, guide := derive("notes"), derive("guide")
	// Keep the outline in sync with desktop BloodUI/Storage/welcome_documents.blood.
	entries := []welcomeEntry{
		{change{ID: notes, Kind: "folder", Name: "노트"}, nil},
		{change{ID: derive("first"), Kind: "document", Parent: &notes, Name: "첫 노트"}, []welcomeLine{{-1, ""}}},
		{change{ID: guide, Kind: "folder", Name: "스페이서 가이드"}, nil},
		{change{ID: derive("intro"), Kind: "document", Parent: &guide, Name: "스페이서 소개"}, []welcomeLine{
			{-1, "스페이서에 오신 것을 환영합니다."},
			{-1, "조직은 함께 일하는 사람과 작업공간을 묶습니다."},
			{1, "개인 조직의 ‘개인 작업공간’에서 시작합니다."},
			{-1, "워크스페이스 안에는 컬렉션이 있고, 컬렉션 안에는 문서가 있습니다."},
			{3, "‘노트’에서 ‘첫 노트’를 열어 생각을 적어 보세요."},
		}},
		{change{ID: derive("outline"), Kind: "document", Parent: &guide, Name: "개요 작성하기"}, []welcomeLine{
			{-1, "이번 주에 해 보고 싶은 일"},
			{0, "아침에 동네 한 바퀴 걷기"},
			{0, "읽고 싶은 책 한 권 고르기"},
			{-1, "위 목록의 마지막 줄 끝에서 Return을 눌러 할 일을 추가해 보세요."},
			{-1, "Tab으로 들여쓰고 Shift + Tab으로 한 단계 위로 옮겨 보세요."},
			{-1, "첫 항목 옆의 화살표를 눌러 목록을 접고 펼쳐 보세요."},
		}},
		{change{ID: derive("company"), Kind: "document", Parent: &guide, Name: "회사에서 시작하기"}, []welcomeLine{
			{-1, "초대를 받았다면"},
			{0, "조직 관리에서 회사 이름을 확인하고 참여하세요."},
			{0, "회사의 워크스페이스를 열어 업무를 기록하세요."},
			{-1, "내 회사에서 시작하려면"},
			{3, "처음 만들어진 ‘내 회사’는 내가 관리하는 별도 조직입니다."},
			{3, "‘회사 작업공간’의 ‘업무’ 컬렉션에서 ‘첫 업무 노트’를 열어 보세요."},
		}},
	}
	if company {
		work := derive("work")
		entries = []welcomeEntry{
			{change{ID: work, Kind: "folder", Name: "업무"}, nil},
			{change{ID: derive("work-note"), Kind: "document", Parent: &work, Name: "첫 업무 노트"}, []welcomeLine{{-1, ""}}},
		}
	}
	changes := make([]change, len(entries))
	for i, item := range entries {
		doc := item.entry
		doc.Rows = make([]row, len(item.lines))
		for j, line := range item.lines {
			text, err := json.Marshal(line.text)
			if err != nil {
				return err
			}
			doc.Rows[j] = row{
				ID:      derive(doc.ID + "/row/" + strconv.Itoa(j)),
				Rank:    []byte(`"` + strconv.Itoa(j+1) + `"`),
				Content: []byte(`[{"type":"text","text":` + string(text) + `}]`),
			}
			if line.parent >= 0 {
				doc.Rows[j].Parent = &doc.Rows[line.parent].ID
			}
		}
		changes[i] = doc
	}
	op := operation{Workspace: id, ID: derive("seed"), Seed: &seed, Changes: changes, Assets: []asset{}}
	payload, err := json.Marshal(op)
	if err != nil {
		return err
	}
	_, err = s.appendChange(r, catalog.Workspace{ID: id, SourceID: id}, op, payload)
	return err
}

type welcomeLine struct {
	parent int
	text   string
}

type welcomeEntry struct {
	entry change
	lines []welcomeLine
}
