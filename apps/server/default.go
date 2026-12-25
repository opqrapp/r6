package main

import (
	"encoding/json/v2"
	"net/http"
	"path/filepath"
	"strings"

	uuidlib "github.com/google/uuid"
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
	id, seed, err := s.catalog.PersonalWorkspace(r.Context(), current(r), s.localOnly, s.publication(r))
	if err != nil {
		fault(w, err)
		return
	}
	if seed {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
		r.SetPathValue("workspace", id)
		if !s.recheck(w, r) {
			return
		}
		if err := s.seedPersonal(r, id); err != nil {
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
	seed, position := true, int64(0)
	blank := row{ID: derive("row"), Position: &position, Content: []byte(`[{"type":"text","text":""}]`)}
	document := change{ID: derive("document"), Kind: "document", Name: "제목 없음", Rows: []row{blank}, Removed: []string{}}
	op := operation{Workspace: id, ID: derive("seed"), Seed: &seed, Changes: []change{document}, Assets: []asset{}}
	payload, err := json.Marshal(op)
	if err != nil {
		return err
	}
	_, err = s.appendChange(r, filepath.Join(s.root, id), op, payload)
	return err
}
