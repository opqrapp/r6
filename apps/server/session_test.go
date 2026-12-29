package main

import (
	"encoding/json/v2"
	"fmt"
	"io"
	"maps"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/oauth2"

	"r6/server/internal/auth"
	"r6/server/internal/catalog"
)

func TestLoginAPIRequiresFreshProof(t *testing.T) {
	h := serve(t, t.TempDir())
	start, finish := "/v1/auth/google/start", "/v1/auth/google/finish"
	if raw := expect(t, requestAs(h, "", "POST", start, "{}"), 503); !strings.Contains(raw, "google-not-configured") {
		t.Fatal(raw)
	}
	path := filepath.Join(t.TempDir(), "installed.json")
	if err := os.WriteFile(path, []byte(`{"installed":{"client_id":"dev-test.apps.googleusercontent.com","client_secret":"fake"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	var err error
	h.google, err = googleConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	input := fmt.Sprintf(`{"redirectURI":"http://127.0.0.1:12345/callback","codeChallenge":%q}`, oauth2.S256ChallengeFromVerifier(auth.Secret()))
	raw := expect(t, requestAs(h, "", "POST", start, input), 200)
	var attempt auth.Challenge
	if err := json.Unmarshal([]byte(raw), &attempt); err != nil || attempt.AttemptID == "" || attempt.Nonce == "" || attempt.ClientID == "" || !attempt.ExpiresAt.After(time.Now()) || strings.Contains(raw, "fake") {
		t.Fatal(raw)
	}
	body := fmt.Sprintf(`{"attemptID":%q,"code":"test","verifier":%q}`, attempt.AttemptID, auth.Secret())
	expect(t, requestAs(h, "", "POST", finish, body), 401)
	expect(t, requestAs(h, "", "POST", finish, `{"userID":"client-selected"}`), 400)
	expect(t, requestAs(h, "", "POST", start, strings.Repeat("x", 65537)), 413)
	expect(t, requestAs(h, "", "GET", "/v1/me", ""), 401)
	var me catalog.Profile
	raw = expect(t, call(h, "GET", "/v1/me", ""), 200)
	if err := json.Unmarshal([]byte(raw), &me); err != nil || me.Email != "a@example.invalid" || len(me.Organizations) != 1 || me.PersonalOrganizationID == "" || strings.Contains(raw, testToken) {
		t.Fatal(raw)
	}
}

func TestGoogleProfileOnlyInLoginResponse(t *testing.T) {
	h := serve(t, t.TempDir())
	const picture = "https://lh3.googleusercontent.com/a/example"
	for _, tc := range []struct {
		profile auth.GoogleProfile
		want    map[string]string
	}{
		{auth.GoogleProfile{Name: "김하늘", Picture: picture}, map[string]string{"name": "김하늘", "picture": picture}},
		{auth.GoogleProfile{Name: "김하늘"}, map[string]string{"name": "김하늘"}},
		{auth.GoogleProfile{Picture: picture}, map[string]string{"picture": picture}},
		{auth.GoogleProfile{}, nil},
	} {
		w := httptest.NewRecorder()
		r := httptest.NewRequest("POST", "/v1/auth/google/finish", nil)
		h.issueSession(w, r, auth.Identity{Subject: "google", Email: "google@example.invalid", Profile: tc.profile})
		raw := expect(t, w, 200)
		var reply struct {
			Token   string            `json:"sessionToken"`
			Profile map[string]string `json:"googleProfile"`
		}
		if err := json.Unmarshal([]byte(raw), &reply); err != nil || !maps.Equal(reply.Profile, tc.want) ||
			strings.Contains(raw, `"googleProfile"`) != (tc.want != nil) {
			t.Fatalf("incorrect optional profile for %+v: %v", tc.profile, err)
		}
		me := expect(t, requestAs(h, reply.Token, "GET", "/v1/me", ""), 200)
		if strings.Contains(me, `"googleProfile"`) || strings.Contains(me, picture) || strings.Contains(me, "김하늘") {
			t.Fatal("login display claims included in account response")
		}
	}
}

func TestMembershipRemovedWhileUploading(t *testing.T) {
	for _, asset := range []bool{true, false} {
		h := serve(t, t.TempDir())
		a := login(t, h, "a", testToken)
		method, path, data := "POST", changes, seed
		if asset {
			data = "test-asset"
			method, path = "PUT", prefix+"/assets/"+checksum(data)
		}
		reader, writer := io.Pipe()
		r := httptest.NewRequest(method, path, reader)
		r.Header.Set("Authorization", "Bearer "+testToken)
		r.ContentLength = int64(len(data))
		done := make(chan *httptest.ResponseRecorder, 1)
		go func() {
			w := httptest.NewRecorder()
			h.ServeHTTP(w, r)
			reader.Close()
			done <- w
		}()
		if _, err := io.WriteString(writer, data[:1]); err != nil {
			t.Fatal(err)
		}
		sqlExec(t, fixtureDB(t, h), "DELETE FROM memberships WHERE user_id=?", a.UserID)
		if _, err := io.WriteString(writer, data[1:]); err != nil {
			t.Fatal(err)
		}
		writer.Close()
		expect(t, <-done, 404)
		sqlExec(t, fixtureDB(t, h), "INSERT INTO memberships VALUES(?,?,'admin')", a.UserID, a.PersonalOrganizationID)
		expect(t, call(h, "HEAD", path, ""), 404)
	}
}

func TestAdmissionBounds(t *testing.T) {
	h := serve(t, t.TempDir())
	profile := login(t, h, "a", testToken)
	for range 16 {
		done := h.limits.poll(profile.UserID)
		if done == nil {
			t.Fatal("poll quota applied too early")
		}
		defer done()
	}
	w := call(h, "GET", changes+"?wait=1", "")
	expect(t, w, 429)
	if w.Header().Get("Retry-After") == "" {
		t.Fatal("missing backoff")
	}
	expect(t, call(h, "GET", changes, ""), 200)
	h.limits.calls["login"] = 120
	expect(t, call(h, "POST", "/v1/auth/google/start", "{}"), 429)
	expect(t, requestAs(h, probeToken, "GET", "/internal/status?wait=0", ""), 200)
}

func TestLocalWorktreeLogin(t *testing.T) {
	const path = "/v1/auth/worktree"
	h := serve(t, t.TempDir())
	local, err := newHandler(t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	local.catalog = h.catalog
	request := func(s *server, method, path, token string, keys ...string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, path, nil)
		for _, key := range keys {
			r.Header.Add("X-R6-Worktree", key)
		}
		if token != "" {
			r.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		return w
	}
	// Neither the normal server nor a sync-enabled worktree can issue local sessions.
	for _, key := range []string{"", thirdToken} {
		h.worktreeKey = key
		expect(t, request(h, "POST", path, "", thirdToken), 401)
		expect(t, request(h, "POST", path, testToken, thirdToken), 404)
	}
	expect(t, request(local, "POST", path, ""), 401)
	local.worktreeKey = "short"
	expect(t, request(local, "POST", path, "", "short"), 401)
	local.worktreeKey = thirdToken
	expect(t, request(local, "POST", path, ""), 401)
	expect(t, request(local, "POST", path, "", otherToken), 401)
	expect(t, request(local, "POST", path, "", thirdToken, otherToken), 401)
	expect(t, request(local, "GET", path, "", thirdToken), 401)
	expect(t, request(local, "GET", "/v1/me", "", thirdToken), 401)

	account := login(t, local, "a", testToken)
	var previous sessionResponse
	for i := range 2 {
		var session sessionResponse
		raw := expect(t, request(local, "POST", path, "", thirdToken), 200)
		if strings.Contains(raw, `"googleProfile"`) {
			t.Fatal("local login must omit Google profile")
		}
		if err := json.Unmarshal([]byte(raw), &session); err != nil || session.UserID == account.UserID ||
			!validToken(session.SessionToken) || !session.ExpiresAt.After(time.Now()) {
			t.Fatal("missing or invalid local session")
		}
		if i > 0 && (session.UserID != previous.UserID || session.SessionToken == previous.SessionToken) {
			t.Fatal("expected a fresh session for the same worktree account")
		}
		var profile catalog.Profile
		raw = expect(t, request(local, "GET", "/v1/me", session.SessionToken, thirdToken), 200)
		if err := json.Unmarshal([]byte(raw), &profile); err != nil || profile.UserID != session.UserID ||
			profile.Email != "worktree@example.invalid" || profile.PersonalOrganizationID == "" {
			t.Fatal("missing local profile or organization")
		}
		expect(t, request(local, "DELETE", "/v1/session", session.SessionToken, thirdToken), 204)
		expect(t, request(local, "GET", "/v1/me", session.SessionToken, thirdToken), 401)
		previous = session
	}
}
