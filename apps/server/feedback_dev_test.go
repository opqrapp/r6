package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json/v2"
	"encoding/pem"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestDevFeedbackWithoutProfile(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	h := serve(t, t.TempDir())
	h.feedback.mode = feedbackDev
	defer h.startFeedback(t.TempDir())()
	expect(t, requestAs(h, testToken, "POST", "/v1/feedback", "{}"), 503)
	expect(t, requestAs(h, testToken, "GET", "/v1/me", ""), 200)
}

// Exercise the real server intake, queue and publisher with an isolated home
// and a transport that cannot reach the network.
func TestDevFeedback(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("R6_SYNC_TOKEN", "must-not-leak")
	t.Setenv("R6_FEEDBACK_ORIGIN", "https://r6-prod.exe.xyz")
	t.Setenv("R6_FEEDBACK_REVIEW_TOKEN", strings.Repeat("b", 64))
	write := func(name string, data []byte) {
		path := filepath.Join(home, name)
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, data, 0700); err != nil {
			t.Fatal(err)
		}
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	write("fake.pem", pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)}))
	write(".config/r6/feedback/dev.toml", nil)
	write(".local/share/mise/shims/fnox", []byte(`#!/bin/sh
set -eu
test -z "${R6_SYNC_TOKEN-}${R6_FEEDBACK_ORIGIN-}${R6_FEEDBACK_REVIEW_TOKEN-}"
test "$5" = "$HOME/.config/r6/feedback/dev.toml"
test "$6" = exec
test "$7" = --
shift 7
export R6_FEEDBACK_GITHUB_APP_ID=42 R6_FEEDBACK_GITHUB_INSTALLATION_ID=99
export R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE="$HOME/fake.pem"
exec "$@"
`))
	posted := make(chan []byte, 1)
	old := http.DefaultTransport
	defer func() { http.DefaultTransport = old }()
	http.DefaultTransport = directoryTransport(func(r *http.Request) (*http.Response, error) {
		const path = "/repos/opqrapp/dotbeam-feedback"
		response := func(code int, body string) (*http.Response, error) {
			return &http.Response{StatusCode: code, Body: io.NopCloser(strings.NewReader(body))}, nil
		}
		switch r.Method + " " + r.URL.Path {
		case "POST /app/installations/99/access_tokens":
			return response(201, `{"token":"fixture"}`)
		case "GET " + path:
			return response(200, `{"id":1521256285,"full_name":"opqrapp/dotbeam-feedback","private":true,"visibility":"private","has_issues":true}`)
		case "POST " + path + "/issues":
			body, err := io.ReadAll(r.Body)
			if err != nil {
				return nil, err
			}
			select {
			case posted <- body:
			case <-r.Context().Done():
				return nil, r.Context().Err()
			}
			return response(201, "{}")
		}
		return nil, errors.New("unexpected call")
	})
	h := serve(t, t.TempDir())
	h.feedback.mode = feedbackDev
	defer h.startFeedback(t.TempDir())()
	const payload = `{"id":"aaaaaaaa-0000-4000-8000-000000000001","message":"개발 테스트","text":"기기 안에만","category":"bug"}`
	w := requestAs(h, testToken, "POST", "/v1/feedback", payload)
	expect(t, w, 200)
	var reply struct {
		Receipt string `json:"receipt"`
	}
	if json.Unmarshal(w.Body.Bytes(), &reply) != nil || !strings.HasPrefix(reply.Receipt, "FB-") || h.feedback.reviewToken != "" {
		t.Fatal("development feedback not accepted privately")
	}
	select {
	case post := <-posted:
		var issue map[string]string
		if json.Unmarshal(post, &issue) != nil || issue["title"] != "[dev] [오류] macOS · "+reply.Receipt ||
			!strings.Contains(issue["body"], "개발 테스트") || strings.Contains(issue["body"], "기기 안에만") ||
			strings.Contains(issue["body"], "/feedback-files/") {
			t.Fatal("incorrect dev issue or attachment disclosure")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("no immediate issue request")
	}
}
