package main

import (
	"database/sql"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

func (s *server) members(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	if s.directory(w, r) == "" || !s.reserve(w, r) {
		return
	}
	defer s.release()
	list, err := s.commentMembers(r)
	if err != nil {
		fault(w, err)
		return
	}
	if !s.recheck(w, r) {
		return
	}
	writeJSON(w, http.StatusOK, map[string][]catalog.Member{"members": list})
}

func (s *server) commentMembers(r *http.Request) ([]catalog.Member, error) {
	list, err := s.catalog.WorkspaceMembers(r.Context(), current(r), r.PathValue("workspace"))
	if err != nil {
		return nil, err
	}
	if len(list) == 0 {
		return nil, sql.ErrNoRows
	}
	if len(list) > catalog.MaxMembers {
		return nil, errTooLarge
	}
	return list, nil
}

func (s *server) pullComments(w http.ResponseWriter, r *http.Request) {
	s.poll(w, r, "comments", s.sendComments)
}

func (s *server) sendComments(w http.ResponseWriter, r *http.Request, dir string, after int64, allowEmpty bool) bool {
	if !s.reserve(w, r) {
		return true
	}
	defer s.release()
	var batch comments.Page
	db, err := existingDB(r.Context(), dir)
	if errors.Is(err, os.ErrNotExist) {
		err = nil
		if after != 0 {
			err = errConflict
		}
	} else if err == nil {
		batch, err = comments.Read(r.Context(), db, after)
		db.Close()
	}
	if err != nil {
		fault(w, err)
		return true
	}
	if !allowEmpty && len(batch.Events) == 0 {
		return false
	}
	if len(batch.Events) != 0 {
		if !s.recheck(w, r) {
			return true
		}
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	writeJSON(w, http.StatusOK, batch)
	return true
}

func (s *server) postComment(w http.ResponseWriter, r *http.Request) {
	dir := s.directory(w, r)
	if dir == "" || !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, comments.MaxRequest))
	if err != nil {
		fault(w, err)
		return
	}
	// Decode only client fields. In particular, the caller cannot set an author or timestamp.
	var post comments.Post
	if r.URL.RawQuery != "" || json.Unmarshal(raw, &post, json.RejectUnknownMembers(true)) != nil {
		fault(w, errInvalid)
		return
	}
	if err := post.Validate(); err != nil {
		fault(w, err)
		return
	}
	s.workspaceWrites.RLock()
	if !s.recheck(w, r) {
		s.workspaceWrites.RUnlock()
		return
	}
	seq, err := s.appendComment(r, dir, post)
	s.workspaceWrites.RUnlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"seq": seq})
}

func (s *server) appendComment(r *http.Request, dir string, post comments.Post) (int64, error) {
	members, err := s.commentMembers(r)
	if err != nil {
		return 0, err
	}
	emails := make(map[string]string, len(members))
	for _, m := range members {
		emails[m.UserID] = m.Email
	}
	author, ok := emails[current(r)]
	if !ok {
		return 0, sql.ErrNoRows
	}
	payload, err := json.Marshal(post)
	if err != nil {
		return 0, err
	}
	db, err := existingDB(r.Context(), dir)
	if errors.Is(err, os.ErrNotExist) {
		// A new document may still be in the sender's outbox.
		return 0, errConflict
	}
	if err != nil {
		return 0, err
	}
	defer db.Close()
	size := int64(len(payload))
	release, limit := s.reserveWrite(r, size)
	if limit != nil && !errors.Is(limit, errStorage) {
		return 0, limit
	}
	for _, id := range post.Mentions {
		if _, ok := emails[id]; !ok {
			limit = errConflict
			break
		}
	}
	seq, added, err := post.Commit(r.Context(), db, string(payload), current(r), author, limit)
	if release != nil {
		if !added {
			size = 0
		}
		release(size)
	}
	if added {
		s.notify(filepath.Join(dir, "comments"))
	}
	return seq, err
}
