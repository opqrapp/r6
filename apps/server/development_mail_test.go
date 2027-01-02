package main

import (
	"context"
	"crypto/sha256"
	"encoding/json/v2"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

const testDevScheme = "r6-com.opqrapp.r6.dev.00000000-0000-4000-8000-00000000000a.sync"
const devHost = "127.0.0.1:41000"

type mailTransport func(*http.Request) (*http.Response, error)

func (send mailTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	return send(r)
}

func TestDevelopmentAutoMail(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("R6_SYNC_TOKEN", thirdToken)
	fnox := filepath.Join(home, "fake fnox")
	const export = `#!/bin/sh
set -eu
test "$#" = 8
test "$1 $2 $4 $5 $6" = "--no-daemon --config export -f json"
test "$3" = "$HOME/prjs/personal/workkit/projects/r6/dev-email/fnox.toml"
test "$7" = R6_EMAIL_ACCOUNT_ID
test "$8" = R6_EMAIL_API_TOKEN
test -z "${R6_SYNC_TOKEN:-}"
echo '{"secrets":{"R6_EMAIL_ACCOUNT_ID":"0123456789abcdef0123456789abcdef","R6_EMAIL_API_TOKEN":"fake"}}'
`
	if err := os.WriteFile(fnox, []byte(export), 0700); err != nil {
		t.Fatal(err)
	}
	old := http.DefaultTransport
	defer func() { http.DefaultTransport = old }()
	const app = testDevScheme + "://invitations"
	link := fmt.Sprintf("http://%s/dev/invitations/%x", devHost, sha256.Sum256([]byte(testDevScheme)))
	var deliveries int
	recipients := []string{"b@example.invalid", "c@example.invalid", "d@example.invalid", "f@example.invalid"}
	http.DefaultTransport = mailTransport(func(r *http.Request) (*http.Response, error) {
		defer r.Body.Close()
		var msg map[string]string
		const endpoint = "https://api.cloudflare.com/client/v4/accounts/0123456789abcdef0123456789abcdef/email/sending/send"
		if r.Method != http.MethodPost || r.URL.String() != endpoint || r.Header.Get("Authorization") != "Bearer fake" ||
			json.UnmarshalRead(r.Body, &msg) != nil || deliveries >= len(recipients) || !strings.EqualFold(msg["to"], recipients[deliveries]) {
			t.Fatal("invalid development delivery")
		}
		for _, field := range []string{"text", "html"} {
			body := msg[field]
			for _, want := range []string{app, link, "초대를 보낸 Mac", msg["to"], "개발 서버"} {
				if !strings.Contains(body, want) {
					t.Fatal(field, "missing", want)
				}
			}
			for _, bad := range []string{thirdToken, testToken, "fake", "베타", "r6://", ".pkg"} {
				if strings.Contains(body, bad) {
					t.Fatal(field, "unexpected content")
				}
			}
		}
		if !strings.Contains(msg["html"], `href="`+app+`"`) || !strings.Contains(msg["html"], `href="`+link+`"`) ||
			!strings.Contains(msg["html"], ">"+app+"<") {
			t.Fatal("missing development links")
		}
		deliveries++
		status := http.StatusOK
		if deliveries == 3 {
			status = http.StatusForbidden
		}
		reply := fmt.Sprintf(`{"success":true,"result":{"queued":[%q]}}`, msg["to"])
		if deliveries == 3 {
			reply = `{"success":false,"errors":[{"code":10208,"message":"email.sending.error.email.recipient_plan_restricted"}]}`
		}
		if deliveries == 4 {
			reply = `{"success":true,"result":{"suppressed_recipients":["f@example.invalid"]}}`
		}
		return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(reply))}, nil
	})
	h := serve(t, t.TempDir())
	path := organizationsPath + "/" + createTeam(t, h).ID + "/invitations"
	const inviteC = `{"email":"c@example.invalid"}`
	legacy := invitationResult(t, call(h, "POST", path, inviteC))
	if legacy.MailStatus != "disabled" {
		t.Fatal("expected prior disabled invitation")
	}
	h.worktreeKey = thirdToken
	t.Setenv("R6_DEV_LOGS", "1")
	var logs strings.Builder
	h.developmentLog = developmentLogger(true, false, h.worktreeKey, &logs)
	h.configureDevelopmentMail(devHost, testDevScheme, fnox)
	post := func(target, body string) string {
		req := httptest.NewRequest("POST", target, strings.NewReader(body))
		req.Header.Set("X-R6-Worktree", thirdToken)
		req.Header.Set("Authorization", "Bearer "+testToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		return invitationResult(t, w).MailStatus
	}
	if post(path, inviteB) != "sent" || post(path, inviteB) != "sent" || deliveries != 1 {
		t.Fatal("missing or duplicate delivery")
	}
	if post(path, inviteC) != "disabled" || post(path+"/"+legacy.ID+"/resend", "") != "sent" || deliveries != 2 {
		t.Fatal("expected explicit resend only")
	}
	if post(path, `{"email":"d@example.invalid"}`) != "failed" || deliveries != 3 {
		t.Fatal("delivery failure not recorded")
	}

	if post(path, `{"email":"f@example.invalid"}`) != "failed" || deliveries != 4 {
		t.Fatal("expected rejected recipient")
	}
	if err := os.Remove(fnox); err != nil {
		t.Fatal(err)
	}
	if post(path, `{"email":"e@example.invalid"}`) != "failed" || deliveries != 4 {
		t.Fatal("expected local configuration failure")
	}
	h.sendInvitationMail = nil
	if post(path, `{"email":"g@example.invalid"}`) != "disabled" || deliveries != 4 {
		t.Fatal("expected disabled mail")
	}
	const sent = "R6LOG mail EVENT 0 sent\n"
	const ok = "R6LOG invite POST 200 ok\n"
	const want = sent + ok + ok + ok + sent + ok + "R6LOG mail EVENT 403 email.sending.error.email.recipient_plan_restricted 10208\n" + ok +
		"R6LOG mail EVENT 200 mail-suppressed\n" + ok + "R6LOG mail EVENT 0 mail-config\n" + ok +
		"R6LOG mail EVENT 0 disabled\n" + ok
	if logs.String() != want {
		t.Fatal(logs.String())
	}

	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("GET", link, nil))
	if w.Code != 302 || w.Header().Get("Location") != app || w.Header().Get("Cache-Control") != "no-store" {
		t.Fatal("wrong destination")
	}
	for _, target := range []string{link + "?", link + "?next=other", link + "x", strings.Replace(link, "dev", "%64ev", 1), strings.Replace(link, devHost, "example.org", 1), receivedInvitations} {
		expect(t, call(h, "GET", target, ""), 401)
	}
	for _, method := range []string{"POST", "HEAD"} {
		expect(t, call(h, method, link, ""), 401)
	}
	req := httptest.NewRequest("GET", receivedInvitations, nil)
	req.Header.Set("X-R6-Worktree", thirdToken)
	w = httptest.NewRecorder()
	h.ServeHTTP(w, req)
	expect(t, w, 401)
}

func TestDevelopmentMailIsolation(t *testing.T) {
	for _, tc := range []struct {
		key, host, scheme, fnox string
		localOnly               bool
	}{
		{"", devHost, testDevScheme, "/fnox", false},
		{"short", devHost, testDevScheme, "/fnox", false},
		{testToken, devHost, testDevScheme, "/fnox", true},
		{testToken, devHost, testDevScheme, "fnox", false},
		{testToken, "0.0.0.0:41000", testDevScheme, "/fnox", false},
		{testToken, "127.0.0.1:8787", testDevScheme, "/fnox", false},
		{testToken, devHost, "r6-dev", "/fnox", false},
		{testToken, devHost, strings.TrimSuffix(testDevScheme, ".sync"), "/fnox", false},
		{testToken, devHost, strings.Replace(testDevScheme, "a.sync", "A.sync", 1), "/fnox", false},
		{testToken, devHost, testDevScheme + "://other", "/fnox", false},
	} {
		s := server{worktreeKey: tc.key, localOnly: tc.localOnly}
		s.configureDevelopmentMail(tc.host, tc.scheme, tc.fnox)
		if s.developmentLinks != nil || s.sendInvitationMail != nil {
			t.Fatal(tc)
		}
	}
}

func TestDevelopmentMailRecordFailure(t *testing.T) {
	h := serve(t, t.TempDir())
	var logs strings.Builder
	h.developmentLog = log.New(&logs, "R6LOG ", 0)
	h.sendInvitationMail = func(context.Context, catalog.Invitation) error { return nil }
	h.catalog.Close()
	i := catalog.Invitation{ID: "private-id", MailStatus: "sending"}
	h.deliverInvitation(t.Context(), &i)
	if i.MailStatus != "sending" || logs.String() != "R6LOG mail EVENT 0 sent\nR6LOG mail EVENT 0 mail-record\n" {
		t.Fatal(i.MailStatus, logs.String())
	}
}
