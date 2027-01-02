package feedback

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

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
)

type githubTransport func(*http.Request) (*http.Response, error)

func (f githubTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func response(status int, body string) *http.Response {
	return &http.Response{
		StatusCode: status, Header: make(http.Header), Body: io.NopCloser(strings.NewReader(body)),
	}
}

func testGitHub(t *testing.T) (*githubPublisher, *rsa.PublicKey) {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "app.pem")
	encoded := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)})
	if err := os.WriteFile(file, encoded, 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("R6_FEEDBACK_GITHUB_APP_ID", "42")
	t.Setenv("R6_FEEDBACK_GITHUB_INSTALLATION_ID", "99")
	t.Setenv("R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE", file)
	p, err := NewPublisher(Beta)
	if err != nil {
		t.Fatal(err)
	}
	g := p.(*githubPublisher)
	if g.client.CheckRedirect(nil, nil) != http.ErrUseLastResponse {
		t.Fatal("must not follow redirects with review credentials or user content")
	}
	return g, &key.PublicKey
}

func TestFeedbackGitHubConfiguration(t *testing.T) {
	t.Setenv("R6_FEEDBACK_GITHUB_APP_ID", "")
	t.Setenv("R6_FEEDBACK_GITHUB_INSTALLATION_ID", "")
	t.Setenv("R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE", "")
	for _, env := range []Environment{"", "unknown"} {
		if p, err := NewPublisher(env); err == nil || p != nil {
			t.Fatal("invalid environment accepted")
		}
	}
	if p, err := NewPublisher(Beta); err != nil || p != nil {
		t.Fatal("publishing enabled without configuration")
	}
	t.Setenv("R6_FEEDBACK_GITHUB_APP_ID", "42")
	if p, err := NewPublisher(Beta); err == nil || p != nil {
		t.Fatal("incomplete credentials accepted")
	}
}

const privateRepo = `{"id":1521256285,"full_name":"opqrapp/dotbeam-feedback","private":true,"visibility":"private","has_issues":true}`

func TestFeedbackGitHubPublishAndReconcile(t *testing.T) {
	g, public := testGitHub(t)
	const message = "첫째 줄\r\n@all\n```\n![tracker](https://tracker.invalid)"
	const receipt = "FB-0123456789ABCDEFABCD"
	issue := Issue{
		Receipt: receipt, Category: "performance", Message: message,
		Diagnostics: map[string]string{"note": "4행 · 11단어", "unknown": "omit-me"},
		TextURL:     "https://example.org/v1/feedback-files/" + receipt + "/text",
	}
	posted, lookedUp := 0, 0
	body := ""
	g.client.Transport = githubTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.Scheme != "https" || r.URL.Host != "api.github.com" {
			t.Fatal("wrong destination")
		}
		auth := r.Header.Get("Authorization")
		if r.URL.Path == "/app/installations/99/access_tokens" {
			token, err := jwt.ParseSigned(strings.TrimPrefix(auth, "Bearer "), []jose.SignatureAlgorithm{jose.RS256})
			var claims jwt.Claims
			if err != nil || token.Claims(public, &claims) != nil ||
				claims.Validate(jwt.Expected{Issuer: "42", Time: time.Now()}) != nil {
				t.Fatal("invalid GitHub App authentication")
			}
			payload, err := io.ReadAll(r.Body)
			if err != nil || string(payload) != `{"repository_ids":[1521256285],"permissions":{"issues":"write"}}` {
				t.Fatal("expected issue-only token for dedicated repository")
			}
			return response(201, `{"token":"token-for-installation"}`), nil
		}
		if auth != "Bearer token-for-installation" {
			t.Fatal("missing installation authentication")
		}
		switch r.Method + " " + r.URL.Path {
		case "GET /repos/opqrapp/dotbeam-feedback":
			return response(200, privateRepo), nil
		case "POST /repos/opqrapp/dotbeam-feedback/issues":
			posted++
			var v map[string]string
			if err := json.UnmarshalRead(r.Body, &v); err != nil {
				t.Fatal(err)
			}
			body = v["body"]
			if v["title"] != "[beta] [속도] macOS · "+receipt || !strings.HasPrefix(body, issueMarker(receipt)) ||
				!strings.Contains(body, "    첫째 줄\n    @all\n    ```\n    ![tracker]") ||
				!strings.Contains(body, "4행 · 11단어") || !strings.Contains(body, issue.TextURL) ||
				strings.Contains(body, "omit-me") {
				t.Fatalf("unexpected issue: %q", v)
			}
			return response(http.StatusCreated, "{}"), nil
		case "GET /repos/opqrapp/dotbeam-feedback/issues":
			lookedUp++
			if r.URL.Query().Get("state") != "all" {
				t.Fatal("closed issues must also be considered")
			}
			data, _ := json.Marshal([]map[string]string{{"body": body}})
			return response(200, string(data)), nil
		default:
			t.Fatal("unexpected request")
			return nil, nil
		}
	})
	if err := g.Publish(t.Context(), issue, func() error { return nil }); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{receipt, "FB-1234"} {
		if found, err := g.Lookup(t.Context(), id); err != nil || found != (id == receipt) {
			t.Fatal("unexpected lookup", found, err)
		}
	}
	if posted != 1 || lookedUp != 2 {
		t.Fatal("unexpected write or lookup count")
	}
}

func TestFeedbackGitHubFailsClosed(t *testing.T) {
	g, _ := testGitHub(t)
	for _, tc := range []struct {
		repo      string
		status    int
		uncertain bool
	}{
		{strings.Replace(privateRepo, "true", "false", 1), 0, false},
		{strings.Replace(privateRepo, `"visibility":"private"`, `"visibility":"public"`, 1), 0, false},
		{strings.Replace(privateRepo, "1521256285", "23", 1), 0, false},
		{strings.Replace(privateRepo, "dotbeam-feedback", "r6", 1), 0, false},
		{"{}", 0, false},
		{privateRepo, 403, false},
		{privateRepo, 502, true},
		{privateRepo, -1, true},
	} {
		posted := false
		g.client.Transport = githubTransport(func(r *http.Request) (*http.Response, error) {
			switch r.URL.Path {
			case "/app/installations/99/access_tokens":
				return response(201, `{"token":"valid"}`), nil
			case repositoryPath:
				return response(200, tc.repo), nil
			case repositoryPath + "/issues":
				posted = true
				if tc.status < 0 {
					return nil, io.ErrUnexpectedEOF
				}
				return response(tc.status, "secret response"), nil
			default:
				t.Fatal("unexpected request")
				return nil, nil
			}
		})
		err := g.Publish(t.Context(), Issue{Receipt: "FB-1234", Message: "private report"}, func() error { return nil })
		if err == nil || posted != (tc.status != 0) || errors.Is(err, ErrUncertain) != tc.uncertain ||
			strings.Contains(err.Error(), "secret response") {
			t.Fatalf("repository %q status %d, posted %t, err %v", tc.repo, tc.status, posted, err)
		}
	}
}

func TestFeedbackGitHubLostReplyAfterCreation(t *testing.T) {
	ctx, now := t.Context(), time.Now()
	g, _ := testGitHub(t)
	dir := t.TempDir()
	b := openTest(t, dir, false)
	r := sample(t)
	const owner = "private-user-id"
	const origin = "https://feedback.invalid"
	receipt, err := b.Submit(ctx, owner, r, now)
	if err != nil {
		t.Fatal(err)
	}
	base := origin + "/v1/feedback-files/" + receipt + "/"
	var posts, lookups int
	var created string
	g.client.Transport = githubTransport(func(req *http.Request) (*http.Response, error) {
		switch req.Method + " " + req.URL.Path {
		case "POST /app/installations/99/access_tokens":
			return response(201, `{"token":"installation"}`), nil
		case "GET " + repositoryPath:
			return response(200, privateRepo), nil
		case "POST " + repositoryPath + "/issues":
			posts++
			var fields map[string]string
			if err := json.UnmarshalRead(req.Body, &fields); err != nil {
				t.Fatal(err)
			}
			created = fields["body"]
			if !strings.Contains(created, r.Message) || !strings.Contains(created, base+"photo") ||
				!strings.Contains(created, base+"text") || strings.Contains(created, r.Text) ||
				strings.Contains(created, "iVBORw0KGgo") || strings.Contains(created, owner) || strings.Contains(created, r.ID) {
				t.Fatal("issue must contain only the public receipt, selected fields and protected links")
			}
			return nil, io.ErrUnexpectedEOF
		case "GET " + repositoryPath + "/issues":
			lookups++
			found, err := json.Marshal([]map[string]string{{"body": created}})
			if err != nil {
				t.Fatal(err)
			}
			return response(200, string(found)), nil
		default:
			t.Fatal("unrecognized GitHub request")
			return nil, nil
		}
	})
	if err := b.deliver(ctx, g, origin, now); err != nil {
		t.Fatal(err)
	}
	if err := b.Close(); err != nil {
		t.Fatal(err)
	}
	b = openTest(t, dir, false)
	for _, delay := range []time.Duration{6 * time.Minute, 12 * time.Minute} {
		if err := b.deliver(ctx, g, origin, now.Add(delay)); err != nil {
			t.Fatal(err)
		}
	}
	if got, err := b.Status(ctx, owner, r.ID); err != nil || got != receipt || posts != 1 || lookups != 1 {
		t.Fatalf("receipt %q, posts %d, lookups %d, error %v", got, posts, lookups, err)
	}
}

func TestFeedbackIssueEnvironment(t *testing.T) {
	for env, want := range map[Environment]string{Dev: "[dev]", Beta: "[beta]", Prod: "[prod]"} {
		issue := Issue{Receipt: "FB-1234", Message: "[prod] report", PhotoURL: "https://example.org/photo"}
		payload, err := issuePayload(env, issue)
		if err != nil {
			t.Fatal(err)
		}
		var fields map[string]string
		if err := json.Unmarshal(payload, &fields); err != nil || fields["title"] != want+" [피드백] macOS · FB-1234" {
			t.Fatal(env, fields, err)
		}
		if strings.Contains(fields["body"], issue.PhotoURL) != (env != Dev) {
			t.Fatal("unexpected attachment link policy", env)
		}
	}
	if _, err := issuePayload(Dev, Issue{Receipt: "LOCAL-1234"}); !errors.Is(err, ErrInvalid) {
		t.Fatal("local receipt accepted")
	}
}

func TestDevPublisherWithKey(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	data := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)})
	p, err := NewPublisherWithKey(Dev, "42", "99", data)
	if err != nil || p.(*githubPublisher).env != Dev {
		t.Fatal("valid dev configuration rejected", err)
	}
	for _, tc := range []struct {
		env               Environment
		app, installation string
		key               []byte
	}{
		{"", "42", "99", data},
		{Dev, "0", "99", data},
		{Dev, "42", "", data},
		{Dev, "42", "99", nil},
		{Dev, "42", "99", append(data, make([]byte, maxKeySize)...)},
	} {
		if p, err := NewPublisherWithKey(tc.env, tc.app, tc.installation, tc.key); err == nil || p != nil {
			t.Fatal("invalid dev configuration accepted")
		}
	}
}
