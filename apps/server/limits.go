package main

import (
	"net/http"
	"sync"
	"time"
)

type admission struct {
	mu     sync.Mutex
	window time.Time
	calls  map[string]int
	polls  map[string]int
}

func (a *admission) accept(key string, max int) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := time.Now()
	if !now.Before(a.window) {
		a.calls = make(map[string]int)
		a.window = now.Add(time.Minute)
	}
	if a.calls[key] >= max || (len(a.calls) >= 4096 && a.calls[key] == 0) {
		return false
	}
	a.calls[key]++
	return true
}

func (a *admission) poll(user string) func() {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.polls == nil {
		a.polls = make(map[string]int)
	}
	if a.polls[user] >= 16 {
		return nil
	}
	a.polls[user]++
	return func() {
		a.mu.Lock()
		defer a.mu.Unlock()
		a.polls[user]--
		if a.polls[user] == 0 {
			delete(a.polls, user)
		}
	}
}

func limited(w http.ResponseWriter) {
	w.Header().Set("Retry-After", "60")
	fail(w, 429, "rate-limit")
}
