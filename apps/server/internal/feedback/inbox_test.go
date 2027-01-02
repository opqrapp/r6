package feedback

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"image"
	"image/png"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

func sample(t *testing.T) Request {
	t.Helper()
	var photo bytes.Buffer
	if err := png.Encode(&photo, image.NewRGBA(image.Rect(0, 0, 8, 8))); err != nil {
		t.Fatal(err)
	}
	return Request{ID: uuid.NewString(), Message: "한글 입력이 늦어요", Category: Performance,
		Diagnostics: map[string]string{"app": "1.0", "device": "M4", "note": ""},
		Photo:       photo.Bytes(), Text: "비공개 노트"}
}

func openTest(t *testing.T, dir string, local bool) *Inbox {
	t.Helper()
	b, err := Open(dir, local)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { b.Close() })
	return b
}

func TestFeedbackValidation(t *testing.T) {
	for name, change := range map[string]func(*Request){
		"id":                     func(r *Request) { r.ID = "bad-id" },
		"category":               func(r *Request) { r.Category = "other2" },
		"blank":                  func(r *Request) { r.Message = " \t\n" },
		"message":                func(r *Request) { r.Message = strings.Repeat("글", 2731) },
		"diagnostic":             func(r *Request) { r.Diagnostics["path"] = "/secret" },
		"value":                  func(r *Request) { r.Diagnostics["display"] = strings.Repeat("!", 513) },
		"note":                   func(r *Request) { r.Text = strings.Repeat("!", 65537) },
		"missing GitHub photo":   func(r *Request) { r.GitHubPhoto = true; r.Photo = nil },
		"truncated GitHub photo": func(r *Request) { r.GitHubPhoto = true; r.Photo = r.Photo[:len(r.Photo)-1] },
		"trailing payload":       func(r *Request) { r.GitHubPhoto = true; r.Photo = append(r.Photo, 1) },
		"photo":                  func(r *Request) { r.Photo = []byte("not png") },
		"size":                   func(r *Request) { r.Photo = append(r.Photo, make([]byte, 8<<20)...) },
	} {
		t.Run(name, func(t *testing.T) {
			r := sample(t)
			change(&r)
			if r.normalize() {
				t.Fatal("invalid feedback accepted")
			}
		})
	}
}

func TestFeedbackReceipt(t *testing.T) {
	ctx, now := t.Context(), time.Now()
	dir := t.TempDir()
	b := openTest(t, dir, true)
	r := sample(t)
	receipt, err := b.Submit(ctx, "a", r, now)
	if err != nil || !strings.HasPrefix(receipt, "LOCAL-") {
		t.Fatal(receipt, err)
	}
	if err = b.Close(); err != nil {
		t.Fatal(err)
	}
	b = openTest(t, dir, true)
	if got, err := b.Status(ctx, "a", r.ID); err != nil || got != receipt {
		t.Fatal(got, err)
	}
	if _, err := b.Status(ctx, "b", r.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal(err)
	}
	if got, err := b.Submit(ctx, "b", r, now); err != nil || got == receipt {
		t.Fatal(got, err)
	}
	for i := 0; i < 4; i++ {
		if _, err := b.Submit(ctx, "a", sample(t), now); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := b.Submit(ctx, "a", sample(t), now); !errors.Is(err, ErrLimit) {
		t.Fatal(err)
	}
	r.ID = strings.ToUpper(r.ID)
	r.Diagnostics = map[string]string{"device": "M4", "app": "1.0"}
	if got, err := b.Submit(ctx, "a", r, now); err != nil || got != receipt {
		t.Fatal(got, err)
	}
	r.Text += "!"
	if _, err := b.Submit(ctx, "a", r, now); !errors.Is(err, ErrConflict) {
		t.Fatal(err)
	}
	if err := b.expire(ctx, now.Add(retention)); err != nil {
		t.Fatal(err)
	}
	var n int
	if err := b.db.QueryRow("SELECT count(*) FROM inbox WHERE issue IS NOT NULL OR body IS NOT NULL OR photo IS NOT NULL").Scan(&n); err != nil || n != 0 {
		t.Fatal(n, err)
	}
}

type fakePublisher struct {
	sent    []Issue
	result  error
	seen    string
	lookups int
}

func (p *fakePublisher) Publish(_ context.Context, issue Issue, beforePost func() error) error {
	if err := beforePost(); err != nil {
		return err
	}
	p.sent = append(p.sent, issue)
	return p.result
}
func (p *fakePublisher) Lookup(_ context.Context, receipt string) (bool, error) {
	p.lookups++
	return receipt == p.seen, nil
}

func TestFeedbackDelivery(t *testing.T) {
	ctx, now := t.Context(), time.Now()
	dir := t.TempDir()
	b := openTest(t, dir, false)
	r := sample(t)
	receipt, err := b.Submit(ctx, "a", r, now)
	if err != nil {
		t.Fatal(err)
	}
	const origin = "https://feedback.invalid"
	p := &fakePublisher{result: errors.New("unavailable")}
	step := func() {
		t.Helper()
		if err := b.deliver(ctx, p, origin, now); err != nil {
			t.Fatal(err)
		}
		now = now.Add(5 * time.Minute)
	}
	step()
	p.result = ErrUncertain
	step()
	if err = b.Close(); err != nil {
		t.Fatal(err)
	}
	b = openTest(t, dir, false)
	step()
	p.seen = receipt
	step()
	step()
	if len(p.sent) != 2 || p.lookups != 2 {
		t.Fatal(len(p.sent), p.lookups)
	}
	got := p.sent[0]
	base := origin + "/v1/feedback-files/" + receipt + "/"
	if len(got.PhotoPNG) != 0 || len(got.PerformanceCSV) != 0 {
		t.Fatal("legacy attachments promoted to GitHub")
	}
	if got.PhotoURL != base+"photo" || got.TextURL != base+"text" || got.Message != r.Message || len(got.Diagnostics) != 2 || got.Category != "performance" {
		t.Fatal(got)
	}
	var cleared bool
	if err := b.db.QueryRow("SELECT issue IS NULL AND state='published' FROM inbox").Scan(&cleared); err != nil || !cleared {
		t.Fatal(cleared, err)
	}
	for kind, want := range map[File][]byte{Text: []byte(r.Text), Photo: r.Photo} {
		data, err := b.Attachment(ctx, receipt, kind, now)
		if err != nil || !bytes.Equal(data, want) {
			t.Fatal(kind, err)
		}
		if _, err = b.Attachment(ctx, receipt, kind, now.Add(retention)); !errors.Is(err, sql.ErrNoRows) {
			t.Fatal(err)
		}
	}
}

type devPublisher struct {
	fakePublisher
	posted chan Issue
}

func (p *devPublisher) Publish(ctx context.Context, issue Issue, beforePost func() error) error {
	if err := beforePost(); err != nil {
		return err
	}
	select {
	case p.posted <- issue:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func TestDevDelivery(t *testing.T) {
	ctx, now := t.Context(), time.Now()
	dir := t.TempDir()
	b := openTest(t, dir, true)
	old := sample(t)
	old.GitHubPhoto, old.Performance = true, samplePerformance()
	old.Diagnostics["history"] = "local report"
	local, err := b.Submit(ctx, "a", old, now)
	if err != nil {
		t.Fatal(err)
	}
	if err := b.Close(); err != nil {
		t.Fatal(err)
	}

	b = openTest(t, dir, false)
	if got, err := b.Submit(ctx, "a", old, now); err != nil || got != local {
		t.Fatal("local submission was requeued", got, err)
	}
	pending := make(map[string]Request)
	for range 3 {
		r := sample(t)
		r.Diagnostics["history"] = "legacy report"
		receipt, err := b.Submit(ctx, "a", r, now)
		if err != nil || !strings.HasPrefix(receipt, "FB-") {
			t.Fatal(receipt, err)
		}
		pending[receipt] = r
	}
	if len(b.wake) == 0 {
		t.Fatal("no notification after commit")
	}

	worker, cancel := context.WithTimeout(ctx, 2*time.Second)
	done := make(chan struct{})
	p := &devPublisher{posted: make(chan Issue)}
	go func() {
		defer close(done)
		b.Run(worker, p, "")
	}()
	defer func() {
		cancel()
		<-done
	}()
	for len(pending) > 0 {
		select {
		case issue := <-p.posted:
			r, ok := pending[issue.Receipt]
			if !ok || len(issue.PhotoPNG) != 0 || len(issue.PerformanceCSV) != 0 || issue.Message != r.Message || issue.PhotoURL != "" || issue.TextURL != "" {
				t.Fatal("unexpected dev publication", issue)
			}
			for kind, want := range map[File][]byte{Text: []byte(r.Text), Photo: r.Photo} {
				data, err := b.Attachment(ctx, issue.Receipt, kind, now)
				if err != nil || !bytes.Equal(data, want) {
					t.Fatal(kind, err)
				}
			}
			delete(pending, issue.Receipt)
		case <-worker.Done():
			t.Fatal("publication waited for the polling interval")
		}
	}
}

func TestLegacyDigest(t *testing.T) {
	r := sample(t)
	payload, err := json.Marshal(r, json.Deterministic(true))
	if err != nil || bytes.Contains(payload, []byte(`"githubPhoto":`)) || bytes.Contains(payload, []byte(`"performance":`)) {
		t.Fatal("legacy digest input changed", err)
	}
	b := openTest(t, t.TempDir(), false)
	if _, err := b.Submit(t.Context(), "a", r, time.Now()); err != nil {
		t.Fatal(err)
	}
	r.GitHubPhoto = true
	if _, err := b.Submit(t.Context(), "a", r, time.Now()); !errors.Is(err, ErrConflict) {
		t.Fatal("changed photo consent reused legacy receipt", err)
	}
}
