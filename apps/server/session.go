package main

import (
	"context"
	"crypto/subtle"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
	"time"

	"r6/server/internal/auth"
	"r6/server/internal/catalog"
)

type accountKey struct{}

func withUser(ctx context.Context, id string) context.Context {
	return context.WithValue(ctx, accountKey{}, id)
}
func current(r *http.Request) string { return r.Context().Value(accountKey{}).(string) }

func bearer(r *http.Request) string {
	if len(r.Header.Values("Authorization")) != 1 {
		return ""
	}
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok || !validToken(token) {
		return ""
	}
	return token
}

func (s *server) session(w http.ResponseWriter, r *http.Request) string {
	token := bearer(r)
	if token != "" {
		id, err := s.catalog.Authenticate(r.Context(), token, time.Now())
		if err == nil {
			return id
		}
		if !errors.Is(err, sql.ErrNoRows) {
			// Initial authentication runs before ServeMux has recorded the route.
			if r.Pattern == "" && errors.Is(err, context.Canceled) {
				_, r.Pattern = s.mux.Handler(r)
			}
			readFault(w, r, err)
			return ""
		}
	}
	w.Header().Set("WWW-Authenticate", "Bearer")
	fail(w, 401, "unauthorized")
	return ""
}

func (s *server) probe(w http.ResponseWriter, r *http.Request) {
	if s.probeKey == "" || subtle.ConstantTimeCompare([]byte(bearer(r)), []byte(s.probeKey)) != 1 {
		fail(w, 401, "unauthorized")
		return
	}
	if r.Method == "HEAD" {
		active := "0"
		if s.transfers.Load() != 0 {
			active = "1"
		}
		w.Header().Set("X-R6-Transfer-Active", active)
		if s.feedback.submissions != nil && s.feedback.reviewToken != "" {
			w.Header().Set("X-R6-Feedback", "ready")
		}
		w.WriteHeader(204)
		return
	}
	if r.Method == http.MethodGet && r.URL.RawQuery == "attachments=1" {
		writeJSON(w, http.StatusOK, s.trafficReport())
		return
	}
	wait, ok := number(r, "wait")
	if r.Method != "GET" || !ok || wait > 20 {
		fault(w, errInvalid)
		return
	}
	select {
	case <-r.Context().Done():
		return
	case <-s.stopping:
	case <-time.After(time.Duration(wait) * time.Second):
	}
	writeJSON(w, 200, page{})
}

func readRequest(w http.ResponseWriter, r *http.Request, dest any) bool {
	return readSizedRequest(w, r, dest, 16<<10)
}

func readAccessRequest(w http.ResponseWriter, r *http.Request, dest any) bool {
	// Up to 128 verified addresses plus 32 organization grants.
	return readSizedRequest(w, r, dest, 256<<10)
}

func readSizedRequest(w http.ResponseWriter, r *http.Request, dest any, size int64) bool {
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, size))
	if err != nil {
		if r.Pattern == presencePattern && r.Context().Err() == context.Canceled && errors.Is(err, io.ErrUnexpectedEOF) {
			return false
		}
		readFault(w, r, err)
		return false
	}
	if err = json.Unmarshal(data, dest, json.RejectUnknownMembers(true)); err != nil {
		fault(w, errInvalid)
		return false
	}
	return true
}

func (s *server) start(w http.ResponseWriter, r *http.Request) {
	if s.google == nil {
		fail(w, 503, "google-not-configured")
		return
	}
	var in auth.Start
	if !readRequest(w, r, &in) {
		return
	}
	challenge, err := s.google.Start(in, time.Now())
	if errors.Is(err, auth.ErrLimit) {
		limited(w)
		return
	}
	if err != nil {
		fault(w, errInvalid)
		return
	}
	writeJSON(w, 200, challenge)
}

type sessionResponse struct {
	UserID        string             `json:"userID"`
	SessionToken  string             `json:"sessionToken"`
	ExpiresAt     time.Time          `json:"expiresAt"`
	GoogleProfile auth.GoogleProfile `json:"googleProfile,omitzero"`
}

func (s *server) finish(w http.ResponseWriter, r *http.Request) {
	if s.google == nil {
		fail(w, 503, "google-not-configured")
		return
	}
	var in auth.Finish
	if !readRequest(w, r, &in) {
		return
	}
	identity, err := s.google.Finish(r.Context(), in, time.Now())
	if errors.Is(err, auth.ErrUnavailable) {
		fail(w, 503, err.Error())
		return
	}
	if err != nil {
		fail(w, 401, "login-rejected")
		return
	}
	s.issueSession(w, r, identity)
}

func (s *server) issueSession(w http.ResponseWriter, r *http.Request, identity auth.Identity) {
	now := time.Now().UTC().Truncate(time.Second)
	token := auth.Secret()
	expiry := now.Add(30 * 24 * time.Hour)
	user, err := s.catalog.Login(r.Context(), identity.Subject, identity.Email, token, now, expiry)
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, 200, sessionResponse{UserID: user, SessionToken: token, ExpiresAt: expiry, GoogleProfile: identity.Profile})
}

func (s *server) logout(w http.ResponseWriter, r *http.Request) {
	s.workspaceWrites.Lock()
	err := s.catalog.Logout(r.Context(), bearer(r), time.Now())
	if err == nil {
		s.presence.logout(bearer(r))
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	w.WriteHeader(204)
}

func (s *server) me(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if r.URL.RawQuery != "" && (len(q) != 1 || len(q["sharing"]) != 1 || q.Get("sharing") != "1") {
		fault(w, errInvalid)
		return
	}
	profile, err := s.catalog.Profile(r.Context(), current(r))
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !q.Has("sharing") {
		// Previous desktop versions reject a profile with any non-admin role.
		profile.Organizations = slices.DeleteFunc(profile.Organizations, func(o catalog.Organization) bool {
			return o.Role != "admin"
		})
	} else if r.Header.Get("X-R6-Organization-Roles") != "1" {
		// Sharing-aware clients can edit inherited spaces but only know admin and guest.
		for i, org := range profile.Organizations {
			if org.Role == "member" {
				profile.Organizations[i].Role = "guest"
			}
		}
	}
	if q.Has("sharing") && s.adminEmails[strings.ToLower(profile.Email)] {
		_, allowed, err := s.catalog.ServerAdmin(r.Context(), current(r), false)
		if err != nil {
			readFault(w, r, err)
			return
		}
		if allowed {
			writeJSON(w, 200, struct {
				catalog.Profile
				ServerAdmin bool `json:"serverAdmin"`
			}{profile, true})
			return
		}
	}
	writeJSON(w, 200, profile)
}
