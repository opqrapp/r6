package agents

import (
	"encoding/base64"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"testing"
)

func TestWorktreeKeyPersistsAndTokenIsScoped(t *testing.T) {
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", "")
	dir := t.TempDir()
	c, err := Open(dir, false)
	if err != nil || c.key != nil {
		t.Fatal("normal server created a local key", err)
	}
	if _, err = c.Seal("org", "agent", "base", "secret"); !errors.Is(err, ErrKey) {
		t.Fatal(err)
	}
	c, err = Open(dir, true)
	if err != nil {
		t.Fatal(err)
	}
	secret, err := c.Seal("org", "agent", "base", "secret")
	if err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(filepath.Join(dir, "agent.key"))
	if err != nil || info.Mode().Perm() != 0600 || info.Size() != 32 {
		t.Fatal("local key permission or size", err)
	}
	c, err = Open(dir, true)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := c.token("org", "agent", "base", secret); err != nil || got != "secret" {
		t.Fatal("cannot reopen local credential", err)
	}
	for _, scope := range [][3]string{{"other", "agent", "base"}, {"org", "other", "base"}, {"org", "agent", "other"}} {
		if _, err := c.token(scope[0], scope[1], scope[2], secret); !errors.Is(err, ErrKey) {
			t.Fatal("token moved across scopes", err)
		}
	}
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", base64.StdEncoding.EncodeToString(make([]byte, 32)))
	c, err = Open(dir, false)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.token("org", "agent", "base", secret); !errors.Is(err, ErrKey) {
		t.Fatal("wrong server key accepted")
	}
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", "wrong-size")
	if _, err := Open(dir, true); err == nil {
		t.Fatal("malformed explicit key fell back to worktree key")
	}
}

func TestEndpointAndDialPolicy(t *testing.T) {
	for _, s := range []string{
		"http://api.example.com", "https://localhost/v1", "https://127.0.0.1/", "https://[::1]", "https://10.0.0.1",
		"https://example.com:80", "https://example.com/%41", "https://bad@example.com", "https://example.com?token=x",
		"https://[::ffff:192.168.1.1]", "https://api.example.com/../api", "https://api.example.com/#frag",
	} {
		if BaseURL(s) != "" {
			t.Errorf("accepted %q", s)
		}
	}
	if BaseURL("https://API.Example.com:443/v1/chat/completions/") != "https://api.example.com/v1" {
		t.Fatal("endpoint normalization")
	}
	for _, addr := range []string{
		"127.0.0.1:443", "10.0.0.1:443", "169.254.169.254:443", "[::1]:443", "[fe80::1]:443", "[fdff::1]:443",
		"[::ffff:10.1.1.1]:443", "100.64.0.4:443", "8.8.8.8:8080", "[64:ff9b::7f00:1]:443",
	} {
		if checkAddress("tcp", addr, nil) == nil {
			t.Errorf("allowed %s", addr)
		}
	}
	httpClient := newHTTPClient()
	if checkAddress("tcp", "8.8.8.8:443", nil) != nil || httpClient.Transport.(*http.Transport).Proxy != nil ||
		httpClient.CheckRedirect(nil, nil) != http.ErrUseLastResponse {
		t.Fatal("unexpected network policy")
	}
}
