package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json/v2"
	"encoding/pem"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/feedback"
)

func TestFeedbackHTTP(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	const url = "/v1/feedback"
	const id = "AAAAAAAA-0000-4000-8000-000000000001"
	const payload = `{"id":"` + id + `","message":"제보","text":"일정","category":"idea","photo":"","diagnostics":{"note":"4행","system":""}}`
	const lookup = url + "/" + id
	check := func(token, method, path, body string, want int) string {
		t.Helper()
		w := requestAs(h, token, method, path, body)
		if w.Code != want {
			t.Fatalf("%s %s got %d, want %d", method, path, w.Code, want)
		}
		return w.Body.String()
	}
	check(testToken, "POST", url, payload, 503)
	defer h.startFeedback(t.TempDir())()
	check("", "POST", url, payload, 401)
	check(testToken, "GET", lookup, "", 404)
	check(testToken, "POST", url, strings.Replace(payload, `"text"`, `"filename"`, 1), 400)
	check(testToken, "POST", url, strings.Replace(payload, `"photo":""`, `"photo":"?"`, 1), 400)
	check(testToken, "POST", url, strings.Replace(payload, `"photo":""`, `"photo":"AA=="`, 1), 400)
	got := check(testToken, "POST", url, payload, 200)
	var response struct {
		Receipt string `json:"receipt"`
	}
	if json.Unmarshal([]byte(got), &response, json.RejectUnknownMembers(true)) != nil || !strings.HasPrefix(response.Receipt, "LOCAL-") {
		t.Fatal(got)
	}
	if got != check(testToken, "GET", lookup, "", 200) || got != check(testToken, "POST", url, payload, 200) {
		t.Fatal("receipt changed")
	}
	check(testToken, "POST", url, strings.Replace(payload, "일정", "예산", 1), 409)
	check(otherToken, "GET", lookup, "", 404)
	check(testToken, "GET", feedbackFiles+response.Receipt+"/text", "", 404)
}

func checkFeedbackTransfers(t *testing.T, h *server, want string) {
	t.Helper()
	w := requestAs(h, probeToken, "HEAD", "/internal/status", "")
	if got := w.Header().Get("X-R6-Transfer-Active"); got != want {
		t.Fatalf("feedback transfer activity %q, want %q", got, want)
	}
}

type feedbackProbe struct {
	*httptest.ResponseRecorder
	check func()
}

func (w feedbackProbe) Write(data []byte) (int, error) {
	w.check()
	return w.ResponseRecorder.Write(data)
}

func TestFeedbackTransferActivity(t *testing.T) {
	h := serve(t, t.TempDir())
	defer h.startFeedback(t.TempDir())()
	const id = "AAAAAAAA-0000-4000-8000-000000000001"
	const path = "/v1/feedback"
	for _, tc := range []struct {
		body   string
		status int
	}{
		{"{", 400},
		{`{"id":"` + id + `","message":"test","text":"note"}`, 200},
	} {
		observed := false
		duringRead := feedbackProbe{httptest.NewRecorder(), func() {
			checkFeedbackTransfers(t, h, "1")
			observed = true
		}}
		r := httptest.NewRequest("POST", path, io.TeeReader(strings.NewReader(tc.body), duringRead))
		r.Header.Set("Authorization", "Bearer "+testToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		expect(t, w, tc.status)
		if !observed {
			t.Fatal("feedback request body not read")
		}
		checkFeedbackTransfers(t, h, "0")
	}
	r := httptest.NewRequest("GET", path+"/"+id, nil)
	r.Header.Set("Authorization", "Bearer "+testToken)
	w := httptest.NewRecorder()
	h.ServeHTTP(feedbackProbe{w, func() { checkFeedbackTransfers(t, h, "0") }}, r)
	expect(t, w, 200)
	checkFeedbackTransfers(t, h, "0")
}

func TestFeedbackReview(t *testing.T) {
	h := serve(t, t.TempDir())
	inbox, err := feedback.Open(t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	defer inbox.Close()
	const secret = "a-separate-credential-for-reviewers-only"
	h.feedback = feedbackService{inbox: inbox, reviewToken: secret}
	in := feedback.Request{ID: "aaaaaaaa-0000-4000-8000-000000000001", Message: "message", Text: "<script>private note</script>"}
	receipt, err := inbox.Submit(t.Context(), "a", in, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	path := feedbackFiles + receipt + "/text"
	for _, token := range []string{"", testToken, secret} {
		if w := requestAs(h, token, "GET", path, ""); w.Code != 401 || !strings.HasPrefix(w.Header().Get("WWW-Authenticate"), "Basic ") {
			t.Fatal(w.Code)
		}
	}
	get := func(path, password string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, path, nil)
		req.SetBasicAuth("feedback", password)
		w := httptest.NewRecorder()
		want := "0"
		if password == secret {
			want = "1"
		}
		observed := false
		h.ServeHTTP(feedbackProbe{w, func() {
			checkFeedbackTransfers(t, h, want)
			observed = true
		}}, req)
		if !observed {
			t.Fatal("feedback file response not written")
		}
		checkFeedbackTransfers(t, h, "0")
		return w
	}
	if w := get(path, testToken); w.Code != 401 {
		t.Fatal(w.Code)
	}
	if w := get(path, secret); w.Code != 200 || w.Body.String() != in.Text || w.Header().Get("Cache-Control") != "no-store" ||
		w.Header().Get("X-Content-Type-Options") != "nosniff" || !strings.HasPrefix(w.Header().Get("Content-Disposition"), "attachment;") {
		t.Fatal(w.Code)
	}
	if w := get(path+"/../photo", secret); w.Code != 404 {
		t.Fatal(w.Code)
	}
	in.ID = "aaaaaaaa-0000-4000-8000-000000000002"
	expired, err := inbox.Submit(t.Context(), "a", in, time.Now().Add(-14*24*time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	if w := get(feedbackFiles+expired+"/text", secret); w.Code != 404 {
		t.Fatal(w.Code)
	}
}

func TestFeedbackIncompleteSetup(t *testing.T) {
	for _, url := range []string{"http://example.invalid", "https://example.invalid/other", "https://user:pass@example.invalid", "https://example.invalid?secret=x"} {
		if env, origin := hostedFeedback(url); env != "" || origin != "" {
			t.Fatal(url)
		}
	}
	for _, env := range []feedback.Environment{feedback.Beta, feedback.Prod} {
		url := "https://r6-" + string(env) + ".exe.xyz"
		if got, origin := hostedFeedback(url + "/"); got != env || origin != url {
			t.Fatal("wrong deployment environment", got, origin)
		}
	}
	h := serve(t, t.TempDir())
	t.Setenv("R6_FEEDBACK_ORIGIN", "https://example.invalid")
	t.Setenv("R6_FEEDBACK_GITHUB_APP_ID", "")
	t.Setenv("R6_FEEDBACK_GITHUB_INSTALLATION_ID", "")
	t.Setenv("R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE", "")
	h.feedback.mode = feedbackHosted
	defer h.startFeedback(t.TempDir())()
	if w := requestAs(h, testToken, "POST", "/v1/feedback", "{}"); w.Code != 503 {
		t.Fatal(w.Code)
	}
	if w := requestAs(h, testToken, "GET", "/v1/me", ""); w.Code != 200 {
		t.Fatal(w.Code)
	}
}

func TestFeedbackDeploymentProbe(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "test.pem")
	block := &pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)}
	if err := os.WriteFile(path, pem.EncodeToMemory(block), 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("R6_FEEDBACK_GITHUB_APP_ID", "42")
	t.Setenv("R6_FEEDBACK_GITHUB_INSTALLATION_ID", "99")
	t.Setenv("R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE", path)
	t.Setenv("R6_FEEDBACK_ORIGIN", "https://r6-beta.exe.xyz")
	for _, tc := range []struct {
		name  string
		mode  feedbackMode
		token string
		want  string
	}{
		{"configured", feedbackHosted, strings.Repeat("a", 64), "ready"},
		{"no review token", feedbackHosted, "", ""},
		{"isolated worktree", feedbackLocal, strings.Repeat("a", 64), ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("R6_FEEDBACK_REVIEW_TOKEN", tc.token)
			h := serve(t, t.TempDir())
			h.feedback.mode = tc.mode
			defer h.startFeedback(t.TempDir())()
			probe := func(token string) *httptest.ResponseRecorder {
				return requestAs(h, token, "HEAD", "/internal/status", "")
			}
			if w := probe(probeToken); w.Code != 204 || w.Header().Get("X-R6-Feedback") != tc.want {
				t.Fatalf("probe status %d, feedback %q", w.Code, w.Header().Get("X-R6-Feedback"))
			}
			if w := probe(testToken); w.Code != 401 || w.Header().Get("X-R6-Feedback") != "" {
				t.Fatal("feedback status exposed without probe token")
			}
		})
	}
}
