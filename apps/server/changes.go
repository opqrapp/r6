package main

import (
	"crypto/sha256"
	"encoding/hex"
	"io"
	"net/http"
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
	if dir == "" || !s.reserve(w) {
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
	if !s.reserve(w) {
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
	sum := sha256.Sum256(body)
	seq, err := commit(r.Context(), dir, op, event{
		Payload: string(body), Digest: hex.EncodeToString(sum[:]),
	})
	if err != nil {
		fault(w, err)
		return
	}
	s.notify(dir)
	writeJSON(w, http.StatusOK, map[string]int64{"seq": seq})
}

func (s *server) reserve(w http.ResponseWriter) bool {
	select {
	case s.transfers <- struct{}{}:
		return true
	default:
		fail(w, http.StatusServiceUnavailable, "busy")
		return false
	}
}

func (s *server) release() {
	<-s.transfers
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
		change, cancel := s.watch(dir)
		defer cancel()
		if s.sendPage(w, r, dir, after, false) {
			return
		}
		timer := time.NewTimer(time.Duration(wait) * time.Second)
		defer timer.Stop()
		select {
		case <-r.Context().Done():
			return
		case <-change:
		case <-timer.C:
		}
	}
	s.sendPage(w, r, dir, after, true)
}

func (s *server) sendPage(w http.ResponseWriter, r *http.Request, dir string, after int64, allowEmpty bool) bool {
	if !s.reserve(w) {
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
