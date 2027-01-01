// Package privatetabs keeps the author's current snapshots out of workspace events and projections.
package privatetabs

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"math"
	"time"

	"r6/server/internal/publications"
)

const (
	MaxTabs  = 256
	MaxBytes = 64 << 20
	// Account for durable close receipts, including a close racing the first write.
	ReceiptBytes = 128
)

var (
	ErrGone     = errors.New("gone")
	ErrLocked   = errors.New("locked")
	ErrConflict = errors.New("conflict")
	ErrFull     = errors.New("storage-limit")
)

// The same workspace database can serve multiple document-only aliases.
type Scope struct {
	Workspace string
	Author    string
}

const schema = `
CREATE TABLE IF NOT EXISTS private_tabs (
	workspace TEXT NOT NULL, author TEXT NOT NULL, id TEXT NOT NULL,
	revision INTEGER NOT NULL CHECK(revision >= 0),
	state TEXT NOT NULL CHECK(state IN ('write','seal','close','finish')),
	client TEXT NOT NULL, data BLOB, writer TEXT,
	PRIMARY KEY(workspace,author,id),
	CHECK((state IN ('close','finish')) = (data IS NULL)),
	CHECK(data IS NULL OR (revision > 0 AND length(data) BETWEEN 1 AND 67108864))
) STRICT;
CREATE INDEX IF NOT EXISTS private_tabs_live ON private_tabs(workspace,author,id) WHERE data IS NOT NULL;
CREATE TABLE IF NOT EXISTS private_tab_views (
	workspace TEXT NOT NULL, author TEXT NOT NULL, id TEXT NOT NULL,
	client TEXT NOT NULL, expires INTEGER NOT NULL, expires_nanos INTEGER NOT NULL DEFAULT 999999999,
	PRIMARY KEY(workspace,author,id,client),
	FOREIGN KEY(workspace,author,id) REFERENCES private_tabs(workspace,author,id)
) STRICT;`

func ensureSchema(ctx context.Context, tx *sql.Tx) error {
	if _, err := tx.ExecContext(ctx, schema); err != nil {
		return err
	}
	if err := ensureLeasePrecision(ctx, tx); err != nil {
		return err
	}
	var hasWriter bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM pragma_table_info('private_tabs')
		WHERE name='writer')`).Scan(&hasWriter)
	if err != nil || hasWriter {
		return err
	}
	// Avoid rewriting every snapshot to backfill a device ID.
	_, err = tx.ExecContext(ctx, "ALTER TABLE private_tabs ADD COLUMN writer TEXT")
	return err
}

func exists(ctx context.Context, db *sql.DB) (bool, error) {
	var ok bool
	err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='private_tabs')").Scan(&ok)
	return ok, err
}

func Size(ctx context.Context, db *sql.DB) (int64, error) {
	if ok, err := exists(ctx, db); err != nil || !ok {
		return 0, err
	}
	var size int64
	err := db.QueryRowContext(ctx, "SELECT count(*)*? + coalesce(sum(length(data)),0) FROM private_tabs", ReceiptBytes).Scan(&size)
	return size, err
}

type Snapshot struct {
	ID       string `json:"id"`
	Revision int64  `json:"revision"`
	Data     []byte `json:"data,omitzero"`
}

const key = "workspace=? AND author=? AND id=?"

func (scope Scope) Read(ctx context.Context, db *sql.DB, id string) (Snapshot, error) {
	result := Snapshot{ID: id}
	ok, err := exists(ctx, db)
	if err != nil {
		return result, err
	}
	if !ok {
		return result, sql.ErrNoRows
	}
	err = db.QueryRowContext(ctx, "SELECT revision,data FROM private_tabs WHERE "+key,
		scope.Workspace, scope.Author, id).Scan(&result.Revision, &result.Data)
	if err == nil && result.Data == nil {
		err = ErrGone
	}
	return result, err
}

type Mutation struct {
	Original []byte `json:"-"` // A pre-migration receipt may still hold the inline archive.
	ClientID string `json:"clientID"`
	Base     *int64 `json:"base"`
	Action   string `json:"action"`
	Data     []byte `json:"data,omitzero"`
	Force    bool   `json:"force,omitzero"`
}

func (m Mutation) Valid() bool {
	if m.Base == nil || *m.Base < 0 || (m.Force && m.Action != "close") {
		return false
	}
	switch m.Action {
	case "write":
		return len(m.Data) > 0 && len(m.Data) <= MaxBytes && *m.Base < math.MaxInt64
	case "seal", "release", "finish", "close":
		return m.Data == nil
	}
	return false
}

// A seal holds one exact revision until the publishing device either commits its
// local root insertion (finish) or rolls it back (release). An open-view lease expiring
// must never unlock a publication in progress.
func (scope Scope) Apply(ctx context.Context, db *sql.DB, id string, m Mutation, budget int64) (Snapshot, int64, error) {
	result := Snapshot{ID: id}
	if !m.Valid() || m.ClientID == "" || id == "" || scope.Workspace == "" || scope.Author == "" {
		return result, 0, ErrConflict
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return result, 0, err
	}
	defer tx.Rollback()
	if err = ensureSchema(ctx, tx); err != nil {
		return result, 0, err
	}
	// Reclaim the web copy in this transaction before checking write growth.
	// Any rejected write rolls back both changes. A negative budget permits
	// receipt replay only and must never become a new reservation.
	available := budget
	var removed int64
	if m.Action == "write" && isArchived(m.Data) {
		removed, err = publications.Remove(ctx, tx, scope.Author, id)
		if err != nil {
			return result, 0, err
		}
		if removed < 0 || budget > math.MaxInt64-removed {
			return result, 0, ErrConflict
		}
		if budget >= 0 {
			available += removed
		}
	}
	delta, err := scope.change(ctx, tx, &result, m, available)
	if err != nil {
		return result, 0, err
	}
	if delta < math.MinInt64+removed {
		return result, 0, ErrConflict
	}
	delta -= removed
	if delta != 0 && (budget < 0 || delta > budget) {
		return result, 0, ErrFull
	}
	if err = tx.Commit(); err != nil {
		return result, 0, err
	}
	return result, delta, nil
}

func isArchived(data []byte) bool {
	var metadata struct {
		Archived string `json:"archived"`
	}
	return json.Unmarshal(data, &metadata) == nil && metadata.Archived != ""
}

func (scope Scope) change(ctx context.Context, tx *sql.Tx, tab *Snapshot, m Mutation, budget int64) (int64, error) {
	var state, client, writer string
	var size int64
	// Legacy seals recorded only the publishing client. Preserve an unknown
	// writer as '' on release so the publisher cannot claim the write receipt.
	err := tx.QueryRowContext(ctx, `SELECT revision,state,client,
		coalesce(writer,CASE WHEN state='write' THEN client ELSE '' END),
		coalesce(length(data),0) FROM private_tabs WHERE `+key,
		scope.Workspace, scope.Author, tab.ID).Scan(&tab.Revision, &state, &client, &writer, &size)
	if errors.Is(err, sql.ErrNoRows) {
		return scope.create(ctx, tx, tab, m, budget)
	}
	if err != nil {
		return 0, err
	}
	if state == "close" || state == "finish" {
		if m.Action == state && client == m.ClientID && *m.Base == tab.Revision {
			return 0, nil
		}
		return 0, ErrGone
	}
	// A peer can seal and release the revision without owning its write receipt.
	if m.Action == "write" && *m.Base == tab.Revision-1 && writer == m.ClientID {
		var equal bool
		if err := tx.QueryRowContext(ctx, "SELECT data=? OR data=coalesce(?,X'') FROM private_tabs WHERE "+key, m.Data, m.Original,
			scope.Workspace, scope.Author, tab.ID).Scan(&equal); err != nil {
			return 0, err
		}
		if equal {
			return 0, nil
		}
	}
	if *m.Base != tab.Revision {
		return 0, ErrConflict
	}
	if state == "seal" && (client != m.ClientID || m.Action == "write" || m.Action == "close") {
		return 0, ErrLocked
	}
	switch m.Action {
	case "write":
		if budget < 0 || int64(len(m.Data))-size > budget {
			return 0, ErrFull
		}
		tab.Revision++ // Valid bounds the matching base below MaxInt64.
		_, err = tx.ExecContext(ctx, "UPDATE private_tabs SET revision=?,data=?,client=?,writer=? WHERE "+key,
			tab.Revision, m.Data, m.ClientID, m.ClientID, scope.Workspace, scope.Author, tab.ID)
		if err == nil {
			err = scope.open(ctx, tx, m.ClientID, []string{tab.ID}, time.Now(), false)
		}
		return int64(len(m.Data)) - size, err
	case "seal", "release":
		if m.Action == "seal" {
			var data []byte
			if err := tx.QueryRowContext(ctx, "SELECT data FROM private_tabs WHERE "+key,
				scope.Workspace, scope.Author, tab.ID).Scan(&data); err != nil {
				return 0, err
			}
			if isArchived(data) {
				return 0, ErrConflict
			}
		}
		next := "seal"
		if m.Action == "release" {
			next = "write"
		}
		if state == next {
			return 0, nil
		}
		_, err = tx.ExecContext(ctx, "UPDATE private_tabs SET state=?,client=?,writer=? WHERE "+key,
			next, m.ClientID, writer, scope.Workspace, scope.Author, tab.ID)
		return 0, err
	case "finish":
		if state != "seal" {
			return 0, ErrConflict
		}
	case "close":
		if !m.Force {
			var other bool
			now := time.Now()
			if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM private_tab_views WHERE `+key+`
				AND client<>? AND (expires,expires_nanos)>(?,?))`,
				scope.Workspace, scope.Author, tab.ID, m.ClientID, now.Unix(), now.Nanosecond()).Scan(&other); err != nil {
				return 0, err
			}
			if other {
				return 0, ErrLocked
			}
		}
	default:
		return 0, ErrConflict
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM private_tab_views WHERE "+key, scope.Workspace, scope.Author, tab.ID); err != nil {
		return 0, err
	}
	_, err = tx.ExecContext(ctx, "UPDATE private_tabs SET data=NULL,writer=NULL,state=?,client=? WHERE "+key,
		m.Action, m.ClientID, scope.Workspace, scope.Author, tab.ID)
	if err != nil {
		return 0, err
	}
	copied, err := publications.Remove(ctx, tx, scope.Author, tab.ID)
	if err != nil {
		return 0, err
	}
	if copied < 0 || copied > math.MaxInt64-size {
		return 0, ErrConflict
	}
	return -size - copied, nil
}

func (scope Scope) create(ctx context.Context, tx *sql.Tx, tab *Snapshot, m Mutation, budget int64) (int64, error) {
	if *m.Base != 0 || (m.Action != "write" && m.Action != "close") {
		return 0, ErrConflict
	}
	if ReceiptBytes+int64(len(m.Data)) > budget {
		return 0, ErrFull
	}
	var writer *string
	if m.Action == "write" {
		var count int
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM private_tabs WHERE workspace=? AND author=? AND data IS NOT NULL`,
			scope.Workspace, scope.Author).Scan(&count); err != nil {
			return 0, err
		}
		if count >= MaxTabs {
			return 0, ErrFull
		}
		tab.Revision = 1
		writer = &m.ClientID
	}
	_, err := tx.ExecContext(ctx, `INSERT INTO private_tabs(workspace,author,id,revision,state,client,data,writer)
		VALUES(?,?,?,?,?,?,?,?)`,
		scope.Workspace, scope.Author, tab.ID, tab.Revision, m.Action, m.ClientID, m.Data, writer)
	if err == nil && m.Action == "write" {
		err = scope.open(ctx, tx, m.ClientID, []string{tab.ID}, time.Now(), false)
	}
	return ReceiptBytes + int64(len(m.Data)), err
}
