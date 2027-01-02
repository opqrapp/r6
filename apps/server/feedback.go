package main

import (
	"context"
	"crypto/subtle"
	"errors"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"r6/server/internal/feedback"
)

const feedbackFiles = "/v1/feedback-files/"

type feedbackMode string

const (
	feedbackLocal  feedbackMode = "" // Isolated fixtures, verification and older helpers.
	feedbackDev    feedbackMode = "dev"
	feedbackHosted feedbackMode = "hosted"
)

type feedbackService struct {
	mode        feedbackMode
	inbox       *feedback.Inbox
	reviewToken string
	submissions chan struct{}
}

func hostedFeedback(raw string) (feedback.Environment, string) {
	switch origin := strings.TrimSuffix(raw, "/"); origin {
	case "https://r6-beta.exe.xyz":
		return feedback.Beta, origin
	case "https://r6-prod.exe.xyz":
		return feedback.Prod, origin
	default:
		return "", ""
	}
}

// Optional feedback configuration must never block workspace synchronization.
func (s *server) startFeedback(dir string) func() {
	mode := s.feedback.mode
	var p feedback.Publisher
	var origin string
	if mode == feedbackHosted {
		env, url := hostedFeedback(os.Getenv("R6_FEEDBACK_ORIGIN"))
		token := os.Getenv("R6_FEEDBACK_REVIEW_TOKEN")
		publisher, err := feedback.NewPublisher(env)
		if err == nil && publisher != nil && validToken(token) {
			p, origin = publisher, url
			s.feedback.reviewToken = token
		} else {
			log.Print("feedback configuration incomplete; intake disabled")
		}
	} else if mode == feedbackDev {
		publisher, err := devFeedbackPublisher()
		if err != nil {
			log.Print("development feedback configuration unavailable; intake disabled")
		} else {
			p = publisher
		}
	}
	if mode != feedbackHosted {
		if err := os.MkdirAll(dir, 0700); err != nil {
			log.Print("local feedback unavailable")
			return func() {}
		}
	} else if _, err := os.Stat(dir); err != nil {
		if p != nil {
			log.Print("feedback directory unavailable")
		}
		return func() {}
	}
	inbox, err := feedback.Open(dir, mode == feedbackLocal)
	if err != nil {
		log.Print("feedback storage unavailable")
		return func() {}
	}
	s.feedback.inbox = inbox
	if mode == feedbackLocal || p != nil {
		s.feedback.submissions = make(chan struct{}, 2)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		inbox.Run(ctx, p, origin)
	}()
	return func() {
		cancel()
		<-done
		if err := inbox.Close(); err != nil {
			log.Print("feedback storage close failed")
		}
	}
}

func (s *server) receiveFeedback(w http.ResponseWriter, r *http.Request) {
	f := &s.feedback
	if f.inbox == nil || (r.Method == http.MethodPost && f.submissions == nil) {
		fail(w, http.StatusServiceUnavailable, "feedback-unavailable")
		return
	}
	var receipt string
	var err error
	if r.Method == http.MethodPost {
		if !s.limits.accept("feedback/"+current(r), 12) {
			limited(w)
			return
		}
		select {
		case f.submissions <- struct{}{}:
			defer func() { <-f.submissions }()
		default:
			fail(w, http.StatusServiceUnavailable, "busy")
			return
		}
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
		var in feedback.Request
		if !readSizedRequest(w, r, &in, 12<<20) {
			return
		}
		receipt, err = f.inbox.Submit(r.Context(), current(r), in, time.Now())
	} else {
		receipt, err = f.inbox.Status(r.Context(), current(r), r.PathValue("id"))
	}
	switch {
	case err == nil:
		writeJSON(w, http.StatusOK, map[string]string{"receipt": receipt})
	case errors.Is(err, feedback.ErrStorage):
		fail(w, http.StatusServiceUnavailable, "feedback-unavailable")
	case errors.Is(err, feedback.ErrLimit):
		limited(w)
	case errors.Is(err, feedback.ErrInvalid):
		fault(w, errInvalid)
	case errors.Is(err, feedback.ErrConflict):
		fault(w, errConflict)
	default:
		readFault(w, r, err)
	}
}

func (s *server) feedbackFile(w http.ResponseWriter, r *http.Request) {
	f := &s.feedback
	if r.Method != http.MethodGet || f.inbox == nil || f.reviewToken == "" {
		fail(w, http.StatusNotFound, "not-found")
		return
	}
	if !s.limits.accept("feedback-files", 120) {
		limited(w)
		return
	}
	username, password, ok := r.BasicAuth()
	if !ok || len(r.Header.Values("Authorization")) != 1 || username != "feedback" ||
		subtle.ConstantTimeCompare([]byte(password), []byte(f.reviewToken)) != 1 {
		w.Header().Set("WWW-Authenticate", `Basic realm="Feedback"`)
		fail(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	receipt, kind, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, feedbackFiles), "/")
	file := feedback.File(kind)
	data, err := f.inbox.Attachment(r.Context(), receipt, file, time.Now())
	if err != nil {
		readFault(w, r, err)
		return
	}
	w.Header().Set("Content-Security-Policy", "default-src 'none'; sandbox")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	if file == feedback.Photo {
		w.Header().Set("Content-Type", "image/png")
		w.Header().Set("Content-Disposition", `attachment; filename="feedback.png"`)
	} else {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("Content-Disposition", `attachment; filename="feedback.txt"`)
	}
	w.Write(data)
}
