package main

import (
	"database/sql"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

func (s *server) members(w http.ResponseWriter, r *http.Request) {
	q, err := url.ParseQuery(r.URL.RawQuery)
	document := q.Get("document")
	if err != nil || len(q) > 0 && (len(q) != 1 || len(q["document"]) != 1 || !uuid.MatchString(document)) {
		fault(w, errInvalid)
		return
	}
	ws, ok := s.dataWorkspace(w, r)
	if !ok || !s.reserve(w, r) {
		return
	}
	defer s.release()
	if ws.DocumentID != "" {
		if document != "" && document != ws.DocumentID {
			fault(w, sql.ErrNoRows)
			return
		}
		document = ws.DocumentID
	}
	// A draft may not be published yet. Only inherited workspace members
	// can be present before the first grant for this document.
	list, err := s.catalog.VisibleCollaborators(r.Context(), ws.SourceID, document, current(r))
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !s.recheck(w, r) {
		return
	}
	agents, err := s.availableAgents(r.Context(), current(r), ws.OrganizationID)
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, struct {
		Members []catalog.Collaborator `json:"members"`
		Agents  []catalog.Agent        `json:"agents"`
	}{list, agents})
}

func (s *server) pullComments(w http.ResponseWriter, r *http.Request) {
	s.poll(w, r, "comments", s.sendComments)
}

func (s *server) sendComments(w http.ResponseWriter, r *http.Request, ws catalog.Workspace, dir string, after int64, allowEmpty bool) bool {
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
		batch, err = comments.Read(r.Context(), db, after, commentProjection(ws))
		db.Close()
	}
	// A concurrent revocation can remove the projection between the two
	// reads. Never return a stale page or a cursor error after access ended.
	if !s.recheck(w, r) {
		return true
	}
	if err != nil {
		readFault(w, r, err)
		return true
	}
	if !allowEmpty && len(batch.Events) == 0 {
		return false
	}
	if len(batch.Events) != 0 {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	writeCommentPage(w, batch)
	return true
}

func writeCommentPage(w http.ResponseWriter, batch comments.Page) {
	batch.SupportsMentionRanges = true
	batch.SupportsAgents = true
	batch.SupportsAgentEdits = true
	batch.SupportsAssignments = true
	batch.SupportsRowMentions = true
	writeJSON(w, http.StatusOK, batch)
}

// JSON null normally decodes to zero, a valid start or recipient index.
var commentIntegers = json.WithUnmarshalers(json.UnmarshalFromFunc(func(d *jsontext.Decoder, _ *int) error {
	if d.PeekKind() == 'n' {
		return comments.ErrInvalid
	}
	return errors.ErrUnsupported // Use the standard integer decoder.
}))

func (s *server) postComment(w http.ResponseWriter, r *http.Request) {
	ws, ok := s.dataWorkspace(w, r)
	if !ok || !s.reserve(w, r) {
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
	if r.URL.RawQuery != "" || json.Unmarshal(raw, &post, json.RejectUnknownMembers(true), commentIntegers) != nil || post.IsAgent {
		fault(w, errInvalid)
		return
	}
	if err := post.Validate(); err != nil {
		fault(w, err)
		return
	}
	if ws.DocumentID != "" && post.DocumentID != ws.DocumentID {
		fault(w, errConflict)
		return
	}
	s.workspaceWrites.RLock()
	if !s.recheck(w, r) {
		s.workspaceWrites.RUnlock()
		return
	}
	seq, err := s.appendComment(r, ws, post)
	s.workspaceWrites.RUnlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"seq": seq})
}

func commentProjection(ws catalog.Workspace) string {
	if ws.DocumentID != "" {
		return ws.ID
	}
	return ""
}

func (s *server) appendComment(r *http.Request, ws catalog.Workspace, post comments.Post) (int64, error) {
	members, err := s.catalog.VisibleCollaborators(r.Context(), ws.SourceID, post.DocumentID, current(r))
	if err != nil {
		return 0, err
	}
	roster := make(map[string]catalog.Collaborator, len(members))
	for _, m := range members {
		roster[m.UserID] = m
	}
	author, ok := roster[current(r)]
	if !ok {
		return 0, sql.ErrNoRows
	}
	payload, err := json.Marshal(post, json.Deterministic(true))
	if err != nil {
		return 0, err
	}
	// Defaulted fields can make the stored form larger than the request.
	if len(payload) > comments.MaxRequest {
		return 0, comments.ErrTooLarge
	}
	dir := filepath.Join(s.root, ws.SourceID)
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
	names := make(map[string]string)
	if len(post.AgentRevisions) != 0 {
		choices, err := s.availableAgents(r.Context(), current(r), ws.OrganizationID)
		if err != nil {
			if release != nil {
				release(0)
			}
			return 0, err
		}
		for _, a := range choices {
			if post.AgentRevisions[a.ID] == a.Revision {
				names[a.ID] = a.Name
			}
		}
		if len(names) != len(post.AgentRevisions) {
			limit = errConflict
		}
	}
	for _, id := range post.Mentions {
		m, found := roster[id]
		if post.Assignment && (id == author.UserID || (m.Role != "owner" && m.Role != "editor")) {
			limit = errConflict
			break
		}
		if !found && names[id] == "" {
			limit = errConflict
			break
		}
	}
	seq, added, err := post.Commit(r.Context(), db, string(payload), author.UserID, author.Email, commentProjection(ws), limit, names)
	if release != nil {
		if !added {
			size = 0
		}
		release(size)
	}
	if added {
		if len(names) > 0 && post.TargetID == nil {
			s.scheduleAgents(ws.SourceID)
		}
		s.notify(filepath.Join(dir, "comments"))
		s.notify(filepath.Join(documentWatch(dir, post.DocumentID), "comments"))
	}
	return seq, err
}
