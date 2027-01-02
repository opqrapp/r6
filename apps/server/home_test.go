package main

import (
	"bytes"
	"image/png"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
)

func TestPublicHome(t *testing.T) {
	s, err := newHandler(t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	request := func(method, path string, status int) *httptest.ResponseRecorder {
		t.Helper()
		w := httptest.NewRecorder()
		s.ServeHTTP(w, httptest.NewRequest(method, path, nil))
		if w.Code != status {
			t.Fatalf("%s %s returned %d, want %d", method, path, w.Code, status)
		}
		return w
	}
	for _, path := range []string{"/", "/download", "/app.png"} {
		get := request(http.MethodGet, path, http.StatusOK)
		head := request(http.MethodHead, path, http.StatusOK)
		if head.Body.Len() != 0 || head.Header().Get("Content-Length") != strconv.Itoa(get.Body.Len()) {
			t.Fatalf("invalid HEAD response for %s", path)
		}
		if path == "/app.png" {
			if _, err := png.Decode(get.Body); err != nil || get.Header().Get("Content-Type") != "image/png" {
				t.Fatalf("invalid app icon: %v", err)
			}
			continue
		}
		if !bytes.Equal(get.Body.Bytes(), homePage) || get.Header().Get("Content-Type") != "text/html; charset=utf-8" {
			t.Fatalf("invalid home page at %s", path)
		}
	}
	const link = "https://github.com/opqrapp/r6/releases/download/desktop-v0.1.2-beta.9/r6-0.1.2-beta.9-macos-arm64.pkg"
	page := string(homePage)
	for _, part := range []string{`aria-label="닷빔 · dotbeam"`, "Apple Silicon", "macOS 15", "베타", `src="/app.png"`, `href="` + link + `"`} {
		if !strings.Contains(page, part) {
			t.Errorf("missing %q", part)
		}
	}
	if strings.Contains(strings.ToLower(strings.ReplaceAll(page, link, "")), "r6") {
		t.Error("internal name outside the release URL")
	}
	request(http.MethodPost, "/", http.StatusUnauthorized)
	for _, path := range []string{"/v1/me", "/download/private", "/home/index.html", "/app.png/"} {
		request(http.MethodGet, path, http.StatusUnauthorized)
	}
	s.worktreeKey = testToken
	request(http.MethodGet, "/", http.StatusUnauthorized)
}
