package feedback

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"
)

func samplePerformance() string {
	var rows []string
	for _, end := range []int{4000, 10000, 15000, 20000, 25000, 31000} {
		rows = append(rows, fmt.Sprintf(`{"endMs":%d,"cpuPercent":123.5,"footprintBytes":11,"residentBytes":22,"heapBytes":33,"editorBytes":44,"sentBytes":0,"receivedBytes":66}`, end))
	}
	return "[" + strings.Join(rows, ",") + "]"
}

func TestPerformanceValidation(t *testing.T) {
	raw := samplePerformance()
	for old, replacement := range map[string]string{
		`"cpuPercent"`:        `"CpuPercent"`,
		`"sentBytes":0`:       `"sentBytes":null`,
		`"receivedBytes":66`:  `"receivedBytes":-1`,
		`"editorBytes":44,`:   "",
		`"heapBytes":33`:      `"heapBytes":1.5`,
		`"residentBytes":22`:  `"residentBytes":"=1+2"`,
		`"footprintBytes":11`: `"footprintBytes":18446744073709551616`,
		"123.5":               "1e500",
		"123.5,":              "-1,",
		"{":                   `{"path":"secret",`,
		`"endMs":4000`:        `"endMs":4000,"endMs":4000`,
		"10000":               "11000",
		"31000":               "31001",
		"25000":               "24000",
		"15000":               "13999",
		"]":                   ",{}]",
		"[":                   "[" + strings.Repeat(" ", 4096),
	} {
		bad := strings.Replace(raw, old, replacement, 1)
		if _, err := performanceCSV(bad, "history"); !errors.Is(err, ErrInvalid) {
			t.Errorf("accepted %s replaced by %.50s", old, replacement)
		}
	}
	r := sample(t)
	r.Performance = raw
	if _, err := openTest(t, t.TempDir(), false).Submit(t.Context(), "a", r, time.Now()); !errors.Is(err, ErrInvalid) {
		t.Fatal("accepted performance without history", err)
	}
}

type interruptedUpload struct {
	fakePublisher
	inbox  *Inbox
	cancel context.CancelFunc
}

func (p *interruptedUpload) Publish(ctx context.Context, issue Issue, beforePost func() error) error {
	if deadline, ok := ctx.Deadline(); !ok || time.Until(deadline) > 3*time.Minute {
		return errors.New("unbounded upload")
	}
	var queued bool
	if err := p.inbox.db.QueryRow("SELECT state='queued' AND photo IS NULL AND issue IS NOT NULL FROM inbox WHERE receipt=?", issue.Receipt).Scan(&queued); err != nil || !queued {
		return errors.New("invalid upload state")
	}
	p.sent = append(p.sent, issue)
	p.cancel()
	return beforePost()
}

func TestGitHubAttachments(t *testing.T) {
	for _, origin := range []string{"", "https://feedback.invalid"} {
		ctx, now := t.Context(), time.Now()
		dir := t.TempDir()
		b := openTest(t, dir, false)
		r := sample(t)
		r.GitHubPhoto, r.Performance = true, samplePerformance()
		r.Diagnostics["history"] = "30s"
		receipt, err := b.Submit(ctx, "a", r, now)
		if err != nil {
			t.Fatal(err)
		}
		job, cancel := context.WithCancel(ctx)
		p := &interruptedUpload{inbox: b, cancel: cancel}
		if err := b.deliver(job, p, origin, now); err != nil || len(p.sent) != 1 {
			t.Fatal("interrupted upload", err)
		}
		if err := b.Close(); err != nil {
			t.Fatal(err)
		}
		b = openTest(t, dir, false)
		if err := b.deliver(ctx, &p.fakePublisher, origin, now.Add(4*time.Minute)); err != nil || len(p.sent) != 1 {
			t.Fatal("retry before due time", err)
		}
		if err := b.deliver(ctx, &p.fakePublisher, origin, now.Add(5*time.Minute)); err != nil || len(p.sent) != 2 || p.lookups != 0 {
			t.Fatal("missing retry", err)
		}
		var want strings.Builder
		want.WriteString("endMs,cpuPercent,footprintBytes,residentBytes,heapBytes,editorBytes,sentBytes,receivedBytes\n")
		for _, end := range []int{4000, 10000, 15000, 20000, 25000, 31000} {
			fmt.Fprintf(&want, "%d,123.5,11,22,33,44,0,66\n", end)
		}
		for _, issue := range p.sent {
			if issue.Receipt != receipt || !bytes.Equal(issue.PhotoPNG, r.Photo) || string(issue.PerformanceCSV) != want.String() || issue.PhotoURL != "" || (issue.TextURL == "") != (origin == "") {
				t.Fatal("unexpected attachment contents or protected links")
			}
		}
		var cleared bool
		if err := b.db.QueryRow("SELECT state='published' AND issue IS NULL AND photo IS NULL AND body IS NOT NULL FROM inbox").Scan(&cleared); err != nil || !cleared {
			t.Fatal("published attachment state", err)
		}
	}
}

func TestPendingAttachmentsSurviveProtectedFileExpiry(t *testing.T) {
	ctx, now := t.Context(), time.Now()
	dir := t.TempDir()
	b := openTest(t, dir, false)
	r := sample(t)
	r.GitHubPhoto, r.Performance = true, samplePerformance()
	r.Diagnostics["history"] = "30s"
	receipt, err := b.Submit(ctx, "a", r, now)
	if err != nil {
		t.Fatal(err)
	}
	now = now.Add(retention)
	if err := b.expire(ctx, now); err != nil {
		t.Fatal(err)
	}
	p := &fakePublisher{result: ErrUncertain}
	if err := b.deliver(ctx, p, "https://feedback.invalid", now); err != nil || len(p.sent) != 1 {
		t.Fatal(err)
	}
	issue := p.sent[0]
	if !bytes.Equal(issue.PhotoPNG, r.Photo) || len(issue.PerformanceCSV) == 0 || issue.TextURL != "" {
		t.Fatal("pending GitHub attachments lost or protected link retained past expiry")
	}
	p.seen = receipt
	if err := b.deliver(ctx, p, "https://feedback.invalid", now.Add(5*time.Minute)); err != nil || p.lookups != 1 || len(p.sent) != 1 {
		t.Fatal("ambiguous result caused repost", err)
	}
	var cleared bool
	if err := b.db.QueryRow("SELECT state='published' AND issue IS NULL AND photo IS NULL AND body IS NULL FROM inbox").Scan(&cleared); err != nil || !cleared {
		t.Fatal("reconciliation did not clear the original attachments", err)
	}
}
