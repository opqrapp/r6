// Package auth handles the short-lived, one-time Google sign-in exchange.
// It never persists Google credentials or trusts client-supplied user IDs.
package auth

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/coreos/go-oidc/v3/oidc"
	"golang.org/x/oauth2"
)

var (
	ErrRejected    = errors.New("login-rejected")
	ErrLimit       = errors.New("too-many-attempts")
	ErrUnavailable = errors.New("google-unavailable")
	redirect       = regexp.MustCompile(`^http://127\.0\.0\.1:([1-9][0-9]{0,4})/callback$`)
	clientID       = regexp.MustCompile(`^[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$`)
	verifier       = regexp.MustCompile(`^[A-Za-z0-9._~-]{43,128}$`)
)

type Start struct {
	RedirectURI   string `json:"redirectURI"`
	CodeChallenge string `json:"codeChallenge"`
}

type Finish struct {
	AttemptID string `json:"attemptID"`
	Code      string `json:"code"`
	Verifier  string `json:"verifier"`
}

type Challenge struct {
	AttemptID string    `json:"attemptID"`
	ClientID  string    `json:"clientID"`
	Nonce     string    `json:"nonce"`
	ExpiresAt time.Time `json:"expiresAt"`
}

type attempt struct {
	Start
	Challenge
}

type Google struct {
	config  oauth2.Config
	verify  *oidc.IDTokenVerifier
	client  *http.Client
	mu      sync.Mutex
	pending map[string]attempt
}

func Load(path string) (*Google, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var credentials struct {
		Installed struct {
			ID     string `json:"client_id"`
			Secret string `json:"client_secret"`
		} `json:"installed"`
	}
	const limit = 64 << 10
	data, err := io.ReadAll(io.LimitReader(f, limit+1))
	if err != nil || len(data) > limit || json.Unmarshal(data, &credentials) != nil ||
		!clientID.MatchString(credentials.Installed.ID) || credentials.Installed.Secret == "" {
		return nil, errors.New("invalid Google Desktop OAuth configuration")
	}
	client := &http.Client{Timeout: 12 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	cfg := oauth2.Config{
		ClientID: credentials.Installed.ID, ClientSecret: credentials.Installed.Secret,
		Endpoint: oauth2.Endpoint{TokenURL: "https://oauth2.googleapis.com/token", AuthStyle: oauth2.AuthStyleInParams},
	}
	keys := oidc.NewRemoteKeySet(oidc.ClientContext(context.Background(), client), "https://www.googleapis.com/oauth2/v3/certs")
	return &Google{config: cfg, client: client, pending: make(map[string]attempt),
		verify: oidc.NewVerifier("https://accounts.google.com", keys, &oidc.Config{ClientID: cfg.ClientID})}, nil
}

func Secret() string {
	var b [32]byte
	rand.Read(b[:])
	return base64.RawURLEncoding.EncodeToString(b[:])
}

func (g *Google) Start(in Start, now time.Time) (Challenge, error) {
	match := redirect.FindStringSubmatch(in.RedirectURI)
	challenge, err := base64.RawURLEncoding.Strict().DecodeString(in.CodeChallenge)
	if len(match) != 2 || err != nil || len(challenge) != 32 || len(in.CodeChallenge) != 43 {
		return Challenge{}, ErrRejected
	}
	if _, err := strconv.ParseUint(match[1], 10, 16); err != nil {
		return Challenge{}, ErrRejected
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	for id, a := range g.pending {
		if !now.Before(a.ExpiresAt) {
			delete(g.pending, id)
		}
	}
	if len(g.pending) >= 512 {
		return Challenge{}, ErrLimit
	}
	out := Challenge{AttemptID: Secret(), ClientID: g.config.ClientID, Nonce: Secret(), ExpiresAt: now.UTC().Truncate(time.Second).Add(5 * time.Minute)}
	g.pending[out.AttemptID] = attempt{in, out}
	return out, nil
}

func (g *Google) consume(in Finish, now time.Time) (attempt, error) {
	if !verifier.MatchString(in.Verifier) || len(in.Code) == 0 || len(in.Code) > 4096 {
		return attempt{}, ErrRejected
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	a, ok := g.pending[in.AttemptID]
	if !ok || !now.Before(a.ExpiresAt) || subtle.ConstantTimeCompare([]byte(a.CodeChallenge), []byte(oauth2.S256ChallengeFromVerifier(in.Verifier))) != 1 {
		return attempt{}, ErrRejected
	}
	delete(g.pending, in.AttemptID)
	return a, nil
}

type GoogleProfile struct {
	Name    string `json:"name,omitzero"`
	Picture string `json:"picture,omitzero"`
}

type Identity struct {
	Subject, Email string
	Profile        GoogleProfile
}

// Optional display claims must not affect account verification or each other.
func profileText(raw jsontext.Value, limit int) string {
	var text string
	if len(raw) == 0 || json.Unmarshal(raw, &text) != nil || len(text) > limit || strings.IndexFunc(text, unicode.IsControl) >= 0 {
		return ""
	}
	return strings.TrimSpace(text)
}

func (g *Google) Finish(ctx context.Context, in Finish, now time.Time) (Identity, error) {
	a, err := g.consume(in, now)
	if err != nil {
		return Identity{}, err
	}
	ctx, cancel := context.WithTimeout(oidc.ClientContext(ctx, g.client), 15*time.Second)
	defer cancel()
	cfg := g.config
	cfg.RedirectURL = a.RedirectURI
	tokens, err := cfg.Exchange(ctx, in.Code, oauth2.VerifierOption(in.Verifier))
	if err != nil {
		var rejected *oauth2.RetrieveError
		if errors.As(err, &rejected) && rejected.Response.StatusCode == 400 {
			return Identity{}, ErrRejected
		}
		return Identity{}, ErrUnavailable
	}
	raw, ok := tokens.Extra("id_token").(string)
	if !ok {
		return Identity{}, ErrRejected
	}
	token, err := g.verify.Verify(ctx, raw)
	if err != nil || token.Nonce != a.Nonce || token.Subject == "" || len(token.Subject) > 255 || len(token.Audience) != 1 {
		return Identity{}, ErrRejected
	}
	var claims struct {
		Email    string         `json:"email"`
		Verified bool           `json:"email_verified"`
		Party    string         `json:"azp"`
		Name     jsontext.Value `json:"name"`
		Picture  jsontext.Value `json:"picture"`
	}
	if token.Claims(&claims) != nil || len(claims.Email) > 512 || (claims.Party != "" && claims.Party != cfg.ClientID) {
		return Identity{}, ErrRejected
	}
	if !claims.Verified || strings.IndexFunc(claims.Email, unicode.IsControl) >= 0 {
		claims.Email = ""
	}
	profile := GoogleProfile{Name: profileText(claims.Name, 512), Picture: profileText(claims.Picture, 2048)}
	return Identity{Subject: token.Subject, Email: claims.Email, Profile: profile}, nil
}
