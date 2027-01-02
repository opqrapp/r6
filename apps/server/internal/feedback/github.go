package feedback

import (
	"bytes"
	"context"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json/v2"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
)

// Bind both the installation token and the visibility check to the dedicated
// repository. The public source repository must never be a fallback.
const (
	maxKeySize     = 32 << 10
	repositoryID   = 1521256285
	repositoryName = "opqrapp/dotbeam-feedback"
	repositoryPath = "/repos/" + repositoryName
)

type Environment string

const (
	Dev  Environment = "dev"
	Beta Environment = "beta"
	Prod Environment = "prod"
)

type githubPublisher struct {
	env                   Environment
	appID, installationID string
	signer                jose.Signer
	client                http.Client
}

func (env Environment) valid() bool {
	return env == Dev || env == Beta || env == Prod
}

// NewPublisher leaves a server with no feedback configuration offline.
func NewPublisher(env Environment) (Publisher, error) {
	if !env.valid() {
		return nil, errors.New("invalid feedback environment")
	}
	app := os.Getenv("R6_FEEDBACK_GITHUB_APP_ID")
	installation := os.Getenv("R6_FEEDBACK_GITHUB_INSTALLATION_ID")
	path := os.Getenv("R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE")
	if app == "" && installation == "" && path == "" {
		return nil, nil
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, errors.New("cannot open feedback GitHub App key")
	}
	defer file.Close()
	keyPEM, err := io.ReadAll(io.LimitReader(file, maxKeySize+1))
	if err != nil {
		return nil, errors.New("cannot read feedback GitHub App key")
	}
	return NewPublisherWithKey(env, app, installation, keyPEM)
}

// NewPublisherWithKey also accepts a key supplied through a local pipe.
func NewPublisherWithKey(env Environment, app, installation string, keyPEM []byte) (Publisher, error) {
	if !env.valid() {
		return nil, errors.New("invalid feedback environment")
	}
	for _, value := range []string{app, installation} {
		if id, err := strconv.ParseUint(value, 10, 63); err != nil || id == 0 {
			return nil, errors.New("invalid feedback GitHub App or installation ID")
		}
	}
	if len(keyPEM) > maxKeySize {
		return nil, errors.New("feedback GitHub App key too large")
	}
	block, _ := pem.Decode(keyPEM)
	if block == nil {
		return nil, errors.New("cannot read feedback GitHub App key")
	}
	key, err := x509.ParsePKCS1PrivateKey(block.Bytes)
	if err != nil {
		parsed, parseErr := x509.ParsePKCS8PrivateKey(block.Bytes)
		var ok bool
		if key, ok = parsed.(*rsa.PrivateKey); parseErr != nil || !ok {
			return nil, errors.New("invalid feedback GitHub App key")
		}
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: key},
		(&jose.SignerOptions{}).WithType("JWT"))
	if err != nil {
		return nil, errors.New("invalid feedback GitHub App signer")
	}
	return &githubPublisher{
		env: env, appID: app, installationID: installation, signer: signer,
		client: http.Client{
			Timeout:       15 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}, nil
}

func (g *githubPublisher) request(ctx context.Context, method, path, bearer string, payload []byte) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, "https://api.github.com"+path, bytes.NewReader(payload))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+bearer)
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("X-GitHub-Api-Version", "2026-03-10")
	if payload != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	client := g.client
	if strings.HasPrefix(path, repositoryPath+"/contents/") {
		client.Timeout = 90 * time.Second
		if method == http.MethodGet {
			req.Header.Set("Accept", "application/vnd.github.raw+json")
		}
	}
	return client.Do(req)
}

// Never include response bodies (potentially private issues or tokens) in errors.
func readGitHub(resp *http.Response, expected, limit int, out any) error {
	defer resp.Body.Close()
	if resp.StatusCode != expected {
		return fmt.Errorf("GitHub returned HTTP %d", resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, int64(limit)+1))
	if err != nil || len(data) > limit || json.Unmarshal(data, out) != nil {
		return errors.New("invalid GitHub response")
	}
	return nil
}

type accessScope string

const (
	issueOnly accessScope = "issues"
	withFiles accessScope = "issues-and-contents"
)

func (g *githubPublisher) access(ctx context.Context, mode accessScope) (string, error) {
	now := time.Now()
	claims := jwt.Claims{
		Issuer: g.appID, IssuedAt: jwt.NewNumericDate(now.Add(-time.Minute)),
		Expiry: jwt.NewNumericDate(now.Add(5 * time.Minute)),
	}
	assertion, err := jwt.Signed(g.signer).Claims(claims).Serialize()
	if err != nil {
		return "", errors.New("cannot sign feedback GitHub App token")
	}
	scope := fmt.Appendf(nil, `{"repository_ids":[%d],"permissions":{"issues":"write"}}`, repositoryID)
	if mode == withFiles {
		scope = fmt.Appendf(nil, `{"repository_ids":[%d],"permissions":{"issues":"write","contents":"write"}}`, repositoryID)
	}
	path := "/app/installations/" + g.installationID + "/access_tokens"
	resp, err := g.request(ctx, http.MethodPost, path, assertion, scope)
	if err != nil {
		return "", err
	}
	var auth struct {
		Token string `json:"token"`
	}
	if err := readGitHub(resp, http.StatusCreated, 256<<10, &auth); err != nil {
		return "", err
	}
	if auth.Token == "" {
		return "", errors.New("missing GitHub installation token")
	}
	return auth.Token, g.checkRepository(ctx, auth.Token, mode)
}

func (g *githubPublisher) checkRepository(ctx context.Context, token string, mode accessScope) error {
	resp, err := g.request(ctx, http.MethodGet, repositoryPath, token, nil)
	if err != nil {
		return err
	}
	var repo struct {
		DefaultBranch string `json:"default_branch"`
		ID            int64  `json:"id"`
		Name          string `json:"full_name"`
		Private       bool   `json:"private"`
		Visibility    string `json:"visibility"`
		HasIssues     bool   `json:"has_issues"`
		Archived      bool   `json:"archived"`
		Disabled      bool   `json:"disabled"`
	}
	if err := readGitHub(resp, http.StatusOK, 256<<10, &repo); err != nil {
		return err
	}
	if repo.ID != repositoryID || repo.Name != repositoryName || !repo.Private || repo.Visibility != "private" ||
		!repo.HasIssues || repo.Archived || repo.Disabled ||
		(mode == withFiles && repo.DefaultBranch != "main") {
		return errors.New("private feedback repository unavailable")
	}
	return nil
}

func (g *githubPublisher) Publish(ctx context.Context, issue Issue, beforePost func() error) error {
	payload, err := issuePayload(g.env, issue)
	if err != nil {
		return err
	}
	mode := issueOnly
	if issue.hasFiles() {
		mode = withFiles
	}
	token, err := g.access(ctx, mode)
	if err != nil {
		return err
	}
	if mode == withFiles {
		if err := g.sendFiles(ctx, token, issue); err != nil {
			return err
		}
		if err := g.checkRepository(ctx, token, mode); err != nil {
			return err
		}
	}
	if err := beforePost(); err != nil {
		return err
	}
	resp, err := g.request(ctx, http.MethodPost, repositoryPath+"/issues", token, payload)
	if err != nil {
		return ErrUncertain
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusCreated:
		return nil
	case http.StatusBadRequest, http.StatusUnauthorized, http.StatusForbidden, http.StatusNotFound,
		http.StatusGone, http.StatusUnprocessableEntity, http.StatusTooManyRequests:
		return fmt.Errorf("GitHub rejected feedback issue (HTTP %d)", resp.StatusCode)
	default:
		return ErrUncertain
	}
}

// An absent marker does not prove that a POST failed. Do not issue another
// POST on a negative result. Scan recent issues including closed ones.
func (g *githubPublisher) Lookup(ctx context.Context, receipt string) (bool, error) {
	token, err := g.access(ctx, issueOnly)
	if err != nil {
		return false, err
	}
	const recent = repositoryPath + "/issues?state=all&sort=created&direction=desc&per_page=100"
	resp, err := g.request(ctx, http.MethodGet, recent, token, nil)
	if err != nil {
		return false, err
	}
	var issues []struct {
		Body string `json:"body"`
	}
	if err := readGitHub(resp, http.StatusOK, 8<<20, &issues); err != nil {
		return false, err
	}
	for _, issue := range issues {
		if strings.HasPrefix(issue.Body, issueMarker(receipt)) {
			return true, nil
		}
	}
	return false, nil
}
