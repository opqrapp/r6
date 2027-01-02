package feedback

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json/v2"
	"errors"
	"image/png"
	"net/url"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/google/uuid"
	_ "modernc.org/sqlite"
)

var (
	ErrInvalid  = errors.New("invalid feedback")
	ErrConflict = errors.New("feedback changed")
	ErrLimit    = errors.New("feedback limit")
	ErrStorage  = errors.New("feedback storage unavailable")
)

type Category string

const (
	Unspecified Category = ""
	Bug         Category = "bug"
	Performance Category = "performance"
	Idea        Category = "idea"
	Other       Category = "other"
)

type Request struct {
	ID          string            `json:"id"`
	Message     string            `json:"message"`
	Category    Category          `json:"category"`
	Diagnostics map[string]string `json:"diagnostics"`
	Photo       []byte            `json:"photo"`
	Text        string            `json:"text"`
	GitHubPhoto bool              `json:"githubPhoto,omitzero"`
	Performance string            `json:"performance,omitzero"`
}

func validID(id string) bool {
	parsed, err := uuid.Parse(id)
	return err == nil && parsed != uuid.Nil && strings.EqualFold(parsed.String(), id)
}

func (r *Request) normalize() bool {
	if !validID(r.ID) || len(r.Message) > 8192 || strings.TrimSpace(r.Message) == "" ||
		len(r.Text) > 65536 || len(r.Photo) > 8<<20 || (r.GitHubPhoto && len(r.Photo) == 0) {
		return false
	}
	switch r.Category {
	case Unspecified, Bug, Performance, Idea, Other:
	default:
		return false
	}
	for key, value := range r.Diagnostics {
		switch key {
		case "app", "device", "display", "system", "process", "editor", "sync", "note", "history":
		default:
			return false
		}
		if len(value) > 512 {
			return false
		}
		if value == "" {
			delete(r.Diagnostics, key)
		}
	}
	if len(r.Photo) > 0 {
		cfg, err := png.DecodeConfig(bytes.NewReader(r.Photo))
		if err != nil || int64(cfg.Width)*int64(cfg.Height) > 64<<20 {
			return false
		}
		if r.GitHubPhoto {
			// Match the desktop capture surface before allocating decoded pixels.
			if cfg.Width > 16384 || cfg.Height > 16384 || cfg.Width*cfg.Height > 32<<20 {
				return false
			}
			input := bytes.NewReader(r.Photo)
			if _, err := png.Decode(input); err != nil || input.Len() != 0 {
				return false
			}
		}
	}
	r.ID = strings.ToUpper(r.ID)
	return true
}

const retention = 14 * 24 * time.Hour

// A receipt and its pending publication are the same row. Attachments never
// enter workspace synchronization or the workspace backup directory.
const schema = `
CREATE TABLE IF NOT EXISTS inbox (
    receipt TEXT PRIMARY KEY, owner TEXT NOT NULL, request TEXT NOT NULL,
    created INTEGER NOT NULL, digest BLOB NOT NULL,
    issue BLOB, photo BLOB, body TEXT,
    state TEXT NOT NULL CHECK (state IN ('local','queued','uncertain','published')),
    due INTEGER NOT NULL,
    UNIQUE(owner,request)
) STRICT;
CREATE INDEX IF NOT EXISTS inbox_owner ON inbox(owner,created);
CREATE INDEX IF NOT EXISTS inbox_expiry ON inbox(created) WHERE photo IS NOT NULL OR body IS NOT NULL OR (state='local' AND issue IS NOT NULL);
CREATE INDEX IF NOT EXISTS inbox_due ON inbox(due) WHERE state IN ('queued','uncertain');
`

type Inbox struct {
	db    *sql.DB
	dir   string
	local bool
	wake  chan struct{}
}

func Open(dir string, local bool) (*Inbox, error) {
	dsn := url.URL{Scheme: "file", Path: filepath.Join(dir, "inbox.sqlite"),
		RawQuery: "_txlock=immediate&_pragma=secure_delete(1)&_pragma=busy_timeout(5000)"}
	db, err := sql.Open("sqlite", dsn.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	if _, err = db.Exec(schema); err != nil {
		db.Close()
		return nil, err
	}
	return &Inbox{db: db, dir: dir, local: local, wake: make(chan struct{}, 1)}, nil
}

func (b *Inbox) Close() error { return b.db.Close() }

func (b *Inbox) Status(ctx context.Context, user, id string) (string, error) {
	if !validID(id) {
		return "", ErrInvalid
	}
	var receipt string
	err := b.db.QueryRowContext(ctx, "SELECT receipt FROM inbox WHERE owner=? AND request=?", user, strings.ToUpper(id)).Scan(&receipt)
	return receipt, err
}

func (b *Inbox) Submit(ctx context.Context, user string, r Request, now time.Time) (string, error) {
	if user == "" || !r.normalize() {
		return "", ErrInvalid
	}
	csv, err := performanceCSV(r.Performance, r.Diagnostics["history"])
	if err != nil {
		return "", err
	}
	payload, err := json.Marshal(r, json.Deterministic(true))
	if err != nil {
		return "", err
	}
	digest := sha256.Sum256(payload)
	tx, err := b.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	var receipt string
	var previous []byte
	err = tx.QueryRowContext(ctx, "SELECT receipt,digest FROM inbox WHERE owner=? AND request=?", user, r.ID).Scan(&receipt, &previous)
	if err == nil {
		if !bytes.Equal(digest[:], previous) {
			return "", ErrConflict
		}
		return receipt, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return "", err
	}
	var count int
	if err = tx.QueryRowContext(ctx, "SELECT count(*) FROM inbox WHERE owner=? AND created>?", user, now.Add(-time.Hour).Unix()).Scan(&count); err != nil {
		return "", err
	}
	if count >= 5 {
		return "", ErrLimit
	}
	// Preserve space for synchronization and SQLite rollback journals.
	var disk syscall.Statfs_t
	if err = syscall.Statfs(b.dir, &disk); err != nil || disk.Bsize <= 0 ||
		uint64(disk.Bavail) < (1<<30)/uint64(disk.Bsize) {
		return "", ErrStorage
	}
	var id [10]byte
	rand.Read(id[:])
	prefix, state := "FB-", "queued"
	if b.local {
		prefix, state = "LOCAL-", "local"
	}
	receipt = prefix + strings.ToUpper(hex.EncodeToString(id[:]))
	// GitHub attachments live only with the pending issue. Older screenshots
	// and private text keep their separate protected links and expiry.
	pending := Issue{Receipt: receipt, Message: r.Message, Category: string(r.Category),
		Diagnostics: r.Diagnostics, PerformanceCSV: csv}
	if r.GitHubPhoto {
		pending.PhotoPNG, r.Photo = r.Photo, nil
	}
	issue, err := json.Marshal(pending)
	if err != nil {
		return "", err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO inbox(receipt,owner,request,created,digest,issue,photo,body,state,due)
        VALUES(?,?,?,?,?,?,NULLIF(?,x''),NULLIF(?,''),?,?)`, receipt, user, r.ID, now.Unix(), digest[:], issue, r.Photo, r.Text, state, now.Unix())
	if err != nil {
		return "", err
	}
	if err := tx.Commit(); err != nil {
		return "", err
	}
	if !b.local {
		b.signal()
	}
	return receipt, nil
}

type File string

const (
	Photo File = "photo"
	Text  File = "text"
)

func (b *Inbox) Attachment(ctx context.Context, receipt string, file File, now time.Time) ([]byte, error) {
	var query string
	switch file {
	case Photo:
		query = "SELECT photo FROM inbox WHERE receipt=? AND created>? AND photo IS NOT NULL"
	case Text:
		query = "SELECT body FROM inbox WHERE receipt=? AND created>? AND body IS NOT NULL"
	default:
		return nil, sql.ErrNoRows
	}
	var data []byte
	err := b.db.QueryRowContext(ctx, query, receipt, now.Add(-retention).Unix()).Scan(&data)
	return data, err
}
