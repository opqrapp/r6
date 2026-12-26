// Package agents connects organization profiles to OpenAI-compatible services.
package agents

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"syscall"
)

var (
	ErrKey   = errors.New("agents-not-configured")
	ErrModel = errors.New("model-unavailable")
)

type Client struct {
	HTTP *http.Client
	key  cipher.AEAD
}

func Open(root string, worktree bool) (*Client, error) {
	c := &Client{HTTP: newHTTPClient()}
	var key []byte
	var err error
	if encoded := os.Getenv("R6_AGENT_ENCRYPTION_KEY"); encoded != "" {
		key, err = base64.StdEncoding.DecodeString(encoded)
	} else if worktree {
		key, err = localKey(filepath.Join(root, "agent.key"))
	} else {
		// Sync remains available on servers without agent support configured.
		return c, nil
	}
	if err != nil || len(key) != 32 {
		return nil, errors.New("invalid R6_AGENT_ENCRYPTION_KEY or local agent.key")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	c.key, err = cipher.NewGCMWithRandomNonce(block)
	return c, err
}

// Only the private loopback development server has a local key. Its directory
// is locked before Open and is never used as the production backup key store.
func localKey(path string) ([]byte, error) {
	f, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if errors.Is(err, os.ErrNotExist) {
		key := make([]byte, 32)
		if _, err := rand.Read(key); err != nil {
			return nil, err
		}
		f, err = os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err != nil {
			return nil, err
		}
		_, err = f.Write(key)
		return key, errors.Join(err, f.Sync(), f.Close())
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	stat, err := f.Stat()
	if err != nil || !stat.Mode().IsRegular() || stat.Mode().Perm()&0077 != 0 {
		return nil, ErrKey
	}
	return io.ReadAll(io.LimitReader(f, 33))
}

func tokenScope(org, id, base string) []byte {
	return []byte("r6-agent-v1\x00" + org + "\x00" + id + "\x00" + base)
}

func ValidToken(token string) bool {
	return len(token) > 0 && len(token) <= 4096 && strings.IndexFunc(token, func(r rune) bool {
		return r < 33 || r > 126
	}) < 0
}

func (c *Client) Seal(org, id, base, token string) ([]byte, error) {
	if c.key == nil || !ValidToken(token) {
		return nil, ErrKey
	}
	return c.key.Seal(nil, nil, []byte(token), tokenScope(org, id, base)), nil
}

func (c *Client) token(org, id, base string, sealed []byte) (string, error) {
	if c.key == nil {
		return "", ErrKey
	}
	raw, err := c.key.Open(nil, nil, sealed, tokenScope(org, id, base))
	if err != nil || !ValidToken(string(raw)) {
		return "", ErrKey
	}
	return string(raw), nil
}
