package main

import (
	"context"
	"crypto/sha256"
	"encoding/json/v2"
	"fmt"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sync"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/invitemail"
)

// Set only by the development build scripts. No credential is built into the app.
var developmentScheme, developmentFnox string

var worktreeScheme = regexp.MustCompile(`^r6-com\.opqrapp\.r6\.dev\.[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.sync$`)

type developmentLinks struct {
	host, path, app string
	failures        mailFailures
}

// The digest separates worktrees that reuse a port. The link carries no authority.
func (l *developmentLinks) open(w http.ResponseWriter, r *http.Request) bool {
	if r.Method != http.MethodGet || r.Host != l.host || r.URL.RequestURI() != l.path {
		return false
	}
	w.Header().Set("Referrer-Policy", "no-referrer")
	http.Redirect(w, r, l.app, http.StatusFound)
	return true
}

func (s *server) configureDevelopmentMail(host, scheme, fnox string) {
	if s.localOnly || !validToken(s.worktreeKey) || !worktreeScheme.MatchString(scheme) || !filepath.IsAbs(fnox) {
		return
	}
	addr, err := netip.ParseAddrPort(host)
	if err != nil || addr.Addr().String() != "127.0.0.1" || addr.Port() == 0 || addr.Port() == 8787 {
		return
	}
	links := &developmentLinks{
		host: host,
		path: fmt.Sprintf("/dev/invitations/%x", sha256.Sum256([]byte(scheme))),
		app:  scheme + "://invitations",
	}
	s.developmentLinks = links
	s.sendInvitationMail = func(ctx context.Context, invitation catalog.Invitation) error {
		client, err := developmentClient(ctx, fnox, links)
		if err != nil {
			return err
		}
		return client.Send(ctx, invitation)
	}
}

// Resolve only the mail keys, on demand, outside the desktop process. Do not
// inherit the worktree token, shell overrides or the caller's project config.
func developmentClient(ctx context.Context, fnox string, links *developmentLinks) (*invitemail.Client, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return nil, invitemail.ErrConfig
	}
	config := filepath.Join(home, "prjs/personal/workkit/projects/r6/dev-email/fnox.toml")
	cmd := exec.CommandContext(ctx, fnox, "--no-daemon", "--config", config, "export", "-f", "json",
		"R6_EMAIL_ACCOUNT_ID", "R6_EMAIL_API_TOKEN")
	cmd.Dir = home
	cmd.Env = []string{"HOME=" + home}
	cmd.WaitDelay = time.Second
	var result struct {
		Secrets struct {
			Account string `json:"R6_EMAIL_ACCOUNT_ID"`
			Token   string `json:"R6_EMAIL_API_TOKEN"`
		} `json:"secrets"`
	}
	data, err := cmd.Output()
	if err != nil || json.Unmarshal(data, &result) != nil {
		if ctx.Err() == context.DeadlineExceeded {
			return nil, invitemail.ErrConfigTimeout
		}
		return nil, invitemail.ErrConfig
	}
	return invitemail.NewDevelopment(result.Secrets.Account, result.Secrets.Token, links.app, "http://"+links.host+links.path)
}

// Every resend has a fresh ID. Keep only the most recent failures in this helper process.
type mailFailures struct {
	mu     sync.Mutex
	recent [64]struct{ id, summary string }
	next   int
}

func (m *mailFailures) remember(id, summary string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.recent[m.next].id = id
	m.recent[m.next].summary = summary
	m.next = (m.next + 1) % len(m.recent)
}

func (m *mailFailures) annotate(invitations []catalog.Invitation) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := range invitations {
		for _, failure := range m.recent {
			if failure.id == invitations[i].ID {
				invitations[i].MailFailure = failure.summary
				break
			}
		}
	}
}
