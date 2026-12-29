package auth

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"encoding/json/v2"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	jose "github.com/go-jose/go-jose/v4"
	"golang.org/x/oauth2"
)

const callback = "http://127.0.0.1:48912/callback"

func loadTest(t *testing.T) *Google {
	t.Helper()
	p := filepath.Join(t.TempDir(), "oauth.json")
	if err := os.WriteFile(p, []byte(`{"installed":{"client_id":"dev-test.apps.googleusercontent.com","client_secret":"test-only"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	g, err := Load(p)
	if err != nil {
		t.Fatal(err)
	}
	return g
}

func TestBoundedOneTimeChallenge(t *testing.T) {
	g := loadTest(t)
	now := time.Now()
	secret := Secret()
	start := Start{callback, oauth2.S256ChallengeFromVerifier(secret)}
	for _, uri := range []string{"http://localhost:5000/callback", "http://127.0.0.1:70000/callback", callback + "#extra", callback + "/unexpected", "https://example.invalid/callback"} {
		if _, err := g.Start(Start{uri, start.CodeChallenge}, now); !errors.Is(err, ErrRejected) {
			t.Fatalf("accepted %s", uri)
		}
	}
	attempt, err := g.Start(start, now)
	if err != nil {
		t.Fatal(err)
	}
	request := Finish{AttemptID: attempt.AttemptID, Code: "test", Verifier: Secret()}
	if _, err := g.consume(request, now); !errors.Is(err, ErrRejected) {
		t.Fatal("accepted wrong verifier")
	}
	request.Verifier = secret
	if _, err := g.consume(request, now); err != nil {
		t.Fatal(err)
	}
	if _, err := g.consume(request, now); !errors.Is(err, ErrRejected) {
		t.Fatal("reused attempt")
	}
	for range 512 {
		attempt, err = g.Start(start, now)
		if err != nil {
			t.Fatal(err)
		}
	}
	if _, err = g.Start(start, now); !errors.Is(err, ErrLimit) {
		t.Fatal("unbounded login attempts")
	}
	request.AttemptID = attempt.AttemptID
	if _, err = g.consume(request, attempt.ExpiresAt); !errors.Is(err, ErrRejected) {
		t.Fatal("used expired attempt")
	}
	if _, err = g.Start(start, attempt.ExpiresAt); err != nil {
		t.Fatal(err)
	}
}

func TestGoogleExchangeAndVerification(t *testing.T) {
	g := loadTest(t)
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: key}, nil)
	if err != nil {
		t.Fatal(err)
	}
	const issuer = "https://accounts.google.com"
	const picture = "https://lh3.googleusercontent.com/a/example"
	keys := &oidc.StaticKeySet{PublicKeys: []crypto.PublicKey{&key.PublicKey}}
	g.verify = oidc.NewVerifier(issuer, keys, &oidc.Config{ClientID: g.config.ClientID})
	now := time.Now()
	for _, field := range []string{"ok", "unverified", "profile", "bad-name", "bad-picture", "invalid-profile",
		"iss", "aud", "exp", "sub", "nonce", "azp", "signature"} {
		t.Run(field, func(t *testing.T) {
			secret := Secret()
			a, err := g.Start(Start{callback, oauth2.S256ChallengeFromVerifier(secret)}, now)
			if err != nil {
				t.Fatal(err)
			}
			claims := map[string]any{"iss": issuer, "aud": a.ClientID, "exp": now.Add(time.Hour).Unix(), "sub": "account", "nonce": a.Nonce, "email": "account@example.invalid"}
			claims["email_verified"] = field != "unverified"
			var profile GoogleProfile
			switch field {
			case "profile":
				claims["name"], claims["picture"] = " 김하늘 ", picture
				profile = GoogleProfile{Name: "김하늘", Picture: picture}
			case "bad-name":
				claims["name"], claims["picture"] = []string{"김하늘"}, picture
				profile.Picture = picture
			case "bad-picture":
				claims["name"], claims["picture"] = "김하늘", false
				profile.Name = "김하늘"
			case "invalid-profile":
				claims["name"], claims["picture"] = "김\n하늘", strings.Repeat("a", 2049)
			case "iss", "aud", "nonce", "azp":
				claims[field] = "another"
			case "sub":
				delete(claims, "sub")
			case "exp":
				claims[field] = now.Add(-time.Hour).Unix()
			}
			raw, err := json.Marshal(claims)
			if err != nil {
				t.Fatal(err)
			}
			signed, err := signer.Sign(raw)
			if err != nil {
				t.Fatal(err)
			}
			id, err := signed.CompactSerialize()
			if err != nil {
				t.Fatal(err)
			}
			if field == "signature" {
				id = id[:strings.LastIndex(id, ".")+1] + "ZmFrZQ"
			}
			tokenServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Method != "POST" || r.PostFormValue("redirect_uri") != callback || r.PostFormValue("code_verifier") != secret || r.PostFormValue("client_id") != a.ClientID || r.PostFormValue("code") != "test-code" {
					t.Error("token request lost its original binding")
				}
				w.Header().Set("Content-Type", "application/json")
				fmt.Fprintf(w, `{"access_token":"discard-me","id_token":%q}`, id)
			}))
			defer tokenServer.Close()
			g.config.Endpoint.TokenURL = tokenServer.URL
			identity, err := g.Finish(t.Context(), Finish{a.AttemptID, "test-code", secret}, now)
			switch field {
			case "unverified":
				if err != nil || identity.Subject != "account" || identity.Email != "" {
					t.Fatalf("unverified address used as identity: %+v %v", identity, err)
				}
			case "ok", "profile", "bad-name", "bad-picture", "invalid-profile":
				if err != nil || identity.Subject != "account" || identity.Email != "account@example.invalid" || identity.Profile != profile {
					t.Fatalf("invalid login result: %+v %v", identity, err)
				}
			default:
				if !errors.Is(err, ErrRejected) {
					t.Fatalf("accepted %s: %v", field, err)
				}
			}
		})
	}
}
