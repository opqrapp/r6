package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDevelopmentLoggerIsolation(t *testing.T) {
	for _, tc := range []struct {
		worktree, local bool
		key, flag       string
		enabled         bool
	}{
		{true, false, testToken, "1", true},
		{false, false, testToken, "1", false},
		{true, true, testToken, "1", false},
		{true, false, "bad", "1", false},
		{true, false, testToken, "", false},
		{true, false, testToken, "true", false},
	} {
		t.Setenv("R6_DEV_LOGS", tc.flag)
		var output strings.Builder
		if (developmentLogger(tc.worktree, tc.local, tc.key, &output) != nil) != tc.enabled {
			t.Fatal(tc)
		}
	}
}

func TestDevelopmentLogLifecycle(t *testing.T) {
	t.Setenv("R6_DEV_LOGS", "1")
	h, err := newHandler(t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	var logs, address strings.Builder
	h.worktreeKey = thirdToken
	h.developmentLog = developmentLogger(true, false, h.worktreeKey, &logs)
	if err := h.serveWorktree(&http.Server{Handler: h}, strings.NewReader(""), &address); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(address.String(), "http://127.0.0.1:") || strings.Count(address.String(), "\n") != 1 ||
		logs.String() != "R6LOG server EVENT 0 started\nR6LOG server EVENT 0 stopped\n" {
		t.Fatal(address.String(), logs.String())
	}
}

func TestDevelopmentLogSharing(t *testing.T) {
	t.Setenv("R6_DEV_LOGS", "1")
	h := serve(t, t.TempDir())
	var logs strings.Builder
	h.worktreeKey = thirdToken
	h.developmentLog = developmentLogger(true, false, h.worktreeKey, &logs)
	request := func(method, path, body string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+testToken)
		r.Header.Set("X-R6-Worktree", thirdToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	const path = prefix + "/access"
	expect(t, call(h, "GET", path, ""), 401)
	expect(t, request("POST", changes, seed), 200)
	expect(t, request("HEAD", changes, ""), 204)
	expect(t, request("GET", receivedInvitations, ""), 200)
	expect(t, request("GET", workspaceInvitesPath, ""), 200)
	expect(t, request("DELETE", receivedWorkspaceInvitations+"/"+ws, ""), 404)
	initial := accessResponse(t, request("GET", path, ""))
	body := accessBody(initial.Revision, shareRequest("missing@example.invalid", "editor"))
	expect(t, request("POST", path, body), 404)
	expect(t, request("SECRET", "/private?secret=abcd", ""), 404)
	const want = "R6LOG sync POST 200 ok\nR6LOG invite GET 200 ok\nR6LOG invite DELETE 404 not-found\nR6LOG access GET 200 ok\nR6LOG access POST 404 not-found\nR6LOG server EVENT 404 not-found\n"
	if logs.String() != want {
		t.Fatal(logs.String())
	}
}
