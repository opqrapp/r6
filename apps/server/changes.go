package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strconv"
	"time"
)

type event struct {
	Seq     int64  `json:"seq"`
	Payload string `json:"payload"`
	Digest  string `json:"digest"`
}

type page struct {
	Events  []event `json:"events"`
	HasMore bool    `json:"hasMore"`
}

func (s *server) head(w http.ResponseWriter, r *http.Request) {
	dir := s.directory(w, r)
	if dir == "" || !s.reserve(w, r) {
		return
	}
	defer s.release()
	exists, err := published(r.Context(), dir)
	if err != nil {
		fault(w, err)
		return
	}
	if !exists {
		w.WriteHeader(http.StatusNotFound)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) push(w http.ResponseWriter, r *http.Request) {
	dir := s.directory(w, r)
	if dir == "" {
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
	seq, err := s.appendChange(r, dir, op, body)
	s.workspaceWrites.RUnlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"seq": seq})
}

func (s *server) appendChange(r *http.Request, dir string, op operation, body []byte) (int64, error) {
	sum := sha256.Sum256(body)
	size := int64(len(body))
	release, limit := s.reserveWrite(r, size)
	if limit != nil && !errors.Is(limit, errStorage) {
		return 0, limit
	}
	seq, added, err := commit(r.Context(), dir, op, event{
		Payload: string(body), Digest: hex.EncodeToString(sum[:]),
	}, limit)
	if release != nil {
		if !added {
			size = 0
		}
		release(size)
	}
	if err == nil && added {
		s.notify(dir)
	}
	return seq, err
}

func (s *server) reserve(w http.ResponseWriter, r *http.Request) bool {
	// Reconnecting polls can arrive together. Bound the wait before reading a POST body.
	select {
	case s.slots <- struct{}{}:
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

// Each stream owns its cursor and wakeups. Both must recheck sessions and
// membership when resuming, including after a workspace moves to the trash.
func (s *server) poll(w http.ResponseWriter, r *http.Request, topic string,
	send func(http.ResponseWriter, *http.Request, string, int64, bool) bool) {
	dir := s.directory(w, r)
	if dir == "" {
		return
	}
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
		change, cancel := s.watch(filepath.Join(dir, topic))
		defer cancel()
		// A deletion between the first authorization and watch registration
		// cannot wake this subscriber. Check again before waiting.
		if !s.recheck(w, r) || send(w, r, dir, after, false) {
			return
		}
		select {
		case <-r.Context().Done():
			return
		case <-s.stopping:
			// The first read validated the cursor. Resume from it on the next server.
			writeJSON(w, http.StatusOK, page{})
			return
		case <-change:
		case <-timer.C:
		}
		if !s.recheck(w, r) {
			return
		}
	}
	send(w, r, dir, after, true)
}

func (s *server) sendPage(w http.ResponseWriter, r *http.Request, dir string, after int64, allowEmpty bool) bool {
	if !s.reserve(w, r) {
		return true
	}
	defer s.release()
	batch, err := readPage(r.Context(), dir, after)
	if err != nil {
		fault(w, err)
		return true
	}
	if !allowEmpty && len(batch.Events) == 0 {
		return false
	}
	if len(batch.Events) > 0 {
		// A team member can be removed while an admitted request is waiting
		// for a read slot or fetching a large page.
		if !s.recheck(w, r) {
			return true
		}
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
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

func (s *server) accessChanged(id string) {
	dir := filepath.Join(s.root, id)
	s.notify(dir)
	s.notify(filepath.Join(dir, "comments"))
}

func (s *server) notify(dir string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if item := s.waiters[dir]; item != nil {
		delete(s.waiters, dir)
		close(item.signal)
	}
}
