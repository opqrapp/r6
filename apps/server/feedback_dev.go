package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"r6/server/internal/feedback"
)

// Finder supplies no shell PATH. Read only the linked workkit profile, without
// passing the worktree token or the standalone server's credentials to fnox.
func devFeedbackPublisher() (feedback.Publisher, error) {
	home, err := os.UserHomeDir()
	if err != nil || !filepath.IsAbs(home) {
		return nil, errors.New("missing development home")
	}
	dir := filepath.Join(home, ".config", "r6", "feedback")
	config := filepath.Join(dir, "dev.toml")
	if _, err := os.Stat(config); err != nil {
		return nil, err
	}
	// Stay within the helper's five-second startup deadline. fnox deletes
	// its temporary PEM after its child exits; only the pipe reaches Go.
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	const export = `printf '%s\n%s\n' "$R6_FEEDBACK_GITHUB_APP_ID" "$R6_FEEDBACK_GITHUB_INSTALLATION_ID"
exec /bin/cat "$R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE"`
	fnox := filepath.Join(home, ".local", "share", "mise", "shims", "fnox")
	cmd := exec.CommandContext(ctx, fnox, "--no-daemon", "--if-missing", "error", "--config", config,
		"exec", "--", "/bin/sh", "-ec", export)
	cmd.Dir = dir
	cmd.Env = []string{"HOME=" + home, "PATH=/usr/bin:/bin", "FNOX_CONFIG_DIR=" + dir,
		"FNOX_AGE_KEY_FILE=" + filepath.Join(home, ".config", "fnox", "age.txt")}
	out, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	stop := context.AfterFunc(ctx, func() { out.Close() })
	defer stop()
	const limit = 33 << 10
	data, err := io.ReadAll(io.LimitReader(out, limit+1))
	defer clear(data)
	out.Close()
	if wait := cmd.Wait(); err != nil || wait != nil || len(data) > limit {
		return nil, errors.New("development feedback profile unavailable")
	}
	app, rest, _ := bytes.Cut(data, []byte{'\n'})
	installation, key, _ := bytes.Cut(rest, []byte{'\n'})
	return feedback.NewPublisherWithKey(feedback.Dev, string(app), string(installation), key)
}
