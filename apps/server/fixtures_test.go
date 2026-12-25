package main

import (
	"database/sql"
	"errors"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

const (
	testToken  = "first-test-session-only-for-fixtures"
	otherToken = "second-test-session-only-for-fixtures"
	probeToken = "probe-only-without-data-permissions"
)

func fixtureDB(t *testing.T, s *server) *sql.DB {
	t.Helper()
	db, err := sql.Open("sqlite", filepath.Join(s.root, "catalog.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return db
}

func login(t *testing.T, s *server, sub, token string) catalog.Profile {
	t.Helper()
	now := time.Now()
	user, err := s.catalog.Authenticate(t.Context(), token, now)
	if errors.Is(err, sql.ErrNoRows) {
		user, err = s.catalog.Login(t.Context(), sub, sub+"@example.invalid", token, now, now.Add(time.Hour))
	}
	if err != nil {
		t.Fatal(err)
	}
	profile, err := s.catalog.Profile(t.Context(), user)
	if err != nil {
		t.Fatal(err)
	}
	return profile
}

func serve(t *testing.T, dir string) *server {
	t.Helper()
	h, err := newHandler(dir, false)
	if err != nil {
		t.Fatal(err)
	}
	if err = h.open(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { h.catalog.Close() })
	h.probeKey = probeToken
	profile := login(t, h, "a", testToken)
	db := fixtureDB(t, h)
	for _, id := range []string{ws, other} {
		_, err = db.Exec("INSERT OR IGNORE INTO workspaces VALUES(?,?,?,?,?)", id, profile.PersonalOrganizationID, "자료", profile.UserID, id)
		if err != nil {
			t.Fatal(err)
		}
	}
	return h
}

func requestAs(h http.Handler, token, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+token)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w
}
