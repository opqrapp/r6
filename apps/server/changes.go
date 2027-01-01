package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

type event struct {
	Seq     int64  `json:"seq"`
	Payload string `json:"payload"`
	Digest  string `json:"digest"`
}

type page struct {
	Events  []event `json:"events"`
	HasMore bool    `json:"hasMore"`
	// The internal handoff probe retains its original two-field response.
	SupportsCRDT bool `json:"supportsCRDT,omitzero"`
}

func (s *server) head(w http.ResponseWriter, r *http.Request) {
	ws, ok := s.dataWorkspace(w, r)
	if !ok || !s.reserve(w, r) {
		return
	}
	defer s.release()
	exists, err := published(r.Context(), filepath.Join(s.root, ws.SourceID))
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !exists {
		w.WriteHeader(http.StatusNotFound)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) push(w http.ResponseWriter, r *http.Request) {
	ws, ok := s.dataWorkspace(w, r)
	if !ok {
		return
	}
	if r.ContentLength > maxPayload {
		fail(w, http.StatusRequestEntityTooLarge, "too-large")
		return
	}
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxPayload))
	if err != nil {
		fault(w, err)
		return
	}
	op, err := parse(body, r.PathValue("workspace"))
	if err != nil {
		fault(w, err)
		return
	}
	s.workspaceWrites.RLock()
	if !s.recheck(w, r) {
		s.workspaceWrites.RUnlock()
		return
	}
	seq, err := s.appendChange(r, ws, op, body)
	s.workspaceWrites.RUnlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"seq": seq})
}

func contentHash(body []byte) string {
	sum := sha256.Sum256(body)
	return hex.EncodeToString(sum[:])
}

func eventFor(body []byte) event {
	return event{Payload: string(body), Digest: contentHash(body)}
}

func (s *server) appendChange(r *http.Request, ws catalog.Workspace, op operation, body []byte) (int64, error) {
	dir := filepath.Join(s.root, ws.SourceID)
	size := int64(len(body))
	var guest *submission
	if ws.DocumentID != "" {
		guest = &submission{workspace: ws.ID, body: string(body)}
		var err error
		body, err = op.original(r.Context(), dir, ws)
		if err != nil {
			return 0, err
		}
		size += int64(len(body)) // Both request bodies are bounded by maxPayload.
	}
	release, limit := s.reserveWrite(r, size)
	if limit != nil && !errors.Is(limit, errStorage) {
		return 0, limit
	}
	seq, added, err := commit(r.Context(), dir, op, eventFor(body), guest, limit)
	if release != nil {
		if !added {
			size = 0
		}
		release(size)
	}
	if err == nil && seq == 1 && ws.ExplicitAccess && ws.CanManage {
		err = s.catalog.ConfirmAccess(context.WithoutCancel(r.Context()), ws.SourceID)
	}
	if err == nil && added {
		s.notifyChange(dir, op)
	}
	return seq, err
}

func (s *server) notifyChange(dir string, op operation) {
	s.notify(dir)
	for _, c := range op.Changes {
		if c.Kind == "document" {
			s.notify(documentWatch(dir, c.ID))
		}
	}
}

func (s *server) reserve(w http.ResponseWriter, r *http.Request) bool {
	return reserveSlot(w, r, s.slots)
}

func reserveSlot(w http.ResponseWriter, r *http.Request, slots chan struct{}) bool {
	// Reconnecting polls can arrive together. Bound the wait before reading a POST body.
	select {
	case slots <- struct{}{}:
		return true
	case <-r.Context().Done():
		return false
	case <-time.After(time.Second):
		fail(w, http.StatusServiceUnavailable, "busy")
		return false
	}
}

func (s *server) release() {
	<-s.slots
}

func number(r *http.Request, key string) (int64, bool) {
	q := r.URL.Query()
	if !q.Has(key) {
		return 0, true
	}
	n, err := strconv.ParseInt(q.Get(key), 10, 64)
	return n, err == nil && n >= 0 && len(q[key]) == 1
}

func (s *server) pull(w http.ResponseWriter, r *http.Request) {
	s.poll(w, r, "", s.sendPage)
}

// Each stream has its own cursor and wakeups. Both changes and comments
// honor the same document grants and recheck them on every wakeup.
func (s *server) poll(w http.ResponseWriter, r *http.Request, topic string,
	send func(http.ResponseWriter, *http.Request, catalog.Workspace, string, int64, bool) bool) {
	ws, permitted := s.dataWorkspace(w, r)
	if !permitted {
		return
	}
	dir := filepath.Join(s.root, ws.SourceID)
	after, ok := number(r, "after")
	wait, valid := number(r, "wait")
	if !ok || !valid || wait > 20 {
		fault(w, errInvalid)
		return
	}

	// Subscribe before reading so a commit in between cannot be missed.
	if wait > 0 {
		done := s.limits.poll(current(r))
		if done == nil {
			limited(w)
			return
		}
		defer done()
		timer := time.NewTimer(time.Duration(wait) * time.Second)
		defer timer.Stop()
		change, cancel := s.watch(filepath.Join(documentWatch(dir, ws.DocumentID), topic))
		defer cancel()
		// A deletion between the first authorization and watch registration
		// cannot wake this subscriber. Check again before waiting.
		if !s.recheck(w, r) || send(w, r, ws, dir, after, false) {
			return
		}
		select {
		case <-r.Context().Done():
			return
		case <-s.stopping:
			// The first read validated the cursor. Resume from it on the next server.
			if topic == "comments" {
				writeCommentPage(w, comments.Page{})
			} else {
				writeJSON(w, http.StatusOK, page{SupportsCRDT: true})
			}
			return
		case <-change:
		case <-timer.C:
		}
		if !s.recheck(w, r) {
			return
		}
	}
	send(w, r, ws, dir, after, true)
}

func (s *server) sendPage(w http.ResponseWriter, r *http.Request, ws catalog.Workspace, dir string, after int64, allowEmpty bool) bool {
	if !s.reserve(w, r) {
		return true
	}
	defer s.release()
	var batch page
	var err error
	if ws.DocumentID != "" {
		batch, err = readProjectedPage(r.Context(), dir, ws, after)
	} else {
		batch, err = readPage(r.Context(), dir, after)
	}
	// Access can end while waiting for a slot, even for an up-to-date cursor.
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
	if len(batch.Events) > 0 {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	batch.SupportsCRDT = true
	writeJSON(w, http.StatusOK, batch)
	return true
}

type watch struct {
	signal chan struct{}
	users  int
}

func (s *server) watch(dir string) (<-chan struct{}, func()) {
	s.mu.Lock()
	defer s.mu.Unlock()
	item := s.waiters[dir]
	if item == nil {
		item = &watch{signal: make(chan struct{})}
		s.waiters[dir] = item
	}
	item.users++ // Bounded by the HTTP request limit.
	return item.signal, func() {
		s.mu.Lock()
		defer s.mu.Unlock()
		item.users--
		if item.users == 0 && item == s.waiters[dir] {
			delete(s.waiters, dir)
		}
	}
}

func (s *server) notify(dir string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if item := s.waiters[dir]; item != nil {
		delete(s.waiters, dir)
		close(item.signal)
	}
}

func documentWatch(dir, document string) string {
	if document == "" {
		return dir
	}
	return filepath.Join(dir, "documents", document)
}

func (s *server) notifyWorkspace(dir string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for path, item := range s.waiters {
		if path == dir || strings.HasPrefix(path, dir+string(filepath.Separator)) {
			delete(s.waiters, path)
			close(item.signal)
		}
	}
}
