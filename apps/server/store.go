package main

import (
	"context"
	"database/sql"
	_ "embed"
	"errors"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"time"

	"modernc.org/sqlite"
	sqlite3 "modernc.org/sqlite/lib"
)

const schema = `
CREATE TABLE IF NOT EXISTS assets (hash TEXT PRIMARY KEY, size INTEGER NOT NULL, format TEXT NOT NULL) STRICT;
CREATE TABLE IF NOT EXISTS events (
    seq INTEGER PRIMARY KEY CHECK (seq > 0), operation TEXT NOT NULL UNIQUE,
    digest TEXT NOT NULL, payload TEXT NOT NULL
) STRICT;
CREATE TABLE IF NOT EXISTS entries (
    id TEXT PRIMARY KEY, kind TEXT NOT NULL, parent TEXT, name TEXT NOT NULL,
    asset TEXT, version TEXT NOT NULL, ranked INTEGER NOT NULL DEFAULT 0 CHECK(ranked IN (0,1))
) STRICT;
CREATE UNIQUE INDEX IF NOT EXISTS sibling_names ON entries(ifnull(parent,''),name);
CREATE TABLE IF NOT EXISTS rows (
    id TEXT PRIMARY KEY, document TEXT NOT NULL, parent TEXT, rank TEXT NOT NULL,
    content TEXT NOT NULL
) STRICT;
CREATE INDEX IF NOT EXISTS row_order ON rows(document,parent,rank);
PRAGMA user_version=1;
`

//go:embed projections.sql
var projections string

// Version zero used dense integer positions. Preserve the original event bytes and receipts.
func prepareWorkspace(ctx context.Context, db *sql.DB) error {
	var version int
	if err := db.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil || version == 2 {
		return err
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	// Another opener may have migrated the database before this immediate transaction.
	if err = tx.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil || version == 2 {
		return err
	}
	switch version {
	case 0:
		if err := prepareRanks(ctx, tx); err != nil {
			return err
		}
	case 1:
	default:
		return errors.New("unsupported workspace version")
	}
	if _, err = tx.ExecContext(ctx, projections); err != nil {
		return err
	}
	return tx.Commit()
}

func prepareRanks(ctx context.Context, tx *sql.Tx) error {
	var legacy bool
	if err := tx.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='rows')").Scan(&legacy); err != nil {
		return err
	}
	if legacy {
		var invalid bool
		if err := tx.QueryRowContext(ctx, `SELECT EXISTS(
			SELECT 1 FROM rows GROUP BY document,parent
			HAVING min(position)<>0 OR max(position)<>count(*)-1 OR count(DISTINCT position)<>count(*)
		)`).Scan(&invalid); err != nil {
			return err
		}
		if invalid {
			return errors.New("invalid legacy row positions")
		}
		if _, err := tx.ExecContext(ctx, `
			ALTER TABLE entries ADD COLUMN ranked INTEGER NOT NULL DEFAULT 0 CHECK(ranked IN (0,1));
			DROP INDEX IF EXISTS row_order;
			ALTER TABLE rows RENAME TO legacy_rows;`); err != nil {
			return err
		}
	}
	if _, err := tx.ExecContext(ctx, schema); err != nil {
		return err
	}
	if legacy {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO rows(id,document,parent,rank,content)
			SELECT id,document,parent,printf('8%016x8',position),content FROM legacy_rows;
			DROP TABLE legacy_rows;`); err != nil {
			return err
		}
	}
	return nil
}

// Open only for the duration of one transaction. Subscribers hold no SQLite state.
func openDB(ctx context.Context, dir string) (*sql.DB, error) {
	path := filepath.Join(dir, "workspace.sqlite")
	// Start in WAL mode so Litestream can attach during the first write.
	dsn := url.URL{Scheme: "file", Path: filepath.ToSlash(path),
		RawQuery: "_txlock=immediate&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)"}
	db, err := sql.Open("sqlite", dsn.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	// Simultaneous creators can hit SQLITE_BUSY immediately during the WAL
	// transition. Only retry idempotent setup, never the user's transaction.
	err = prepareWorkspace(ctx, db)
	if code, ok := errors.AsType[*sqlite.Error](err); ok && code.Code() == sqlite3.SQLITE_BUSY {
		select {
		case <-ctx.Done():
			err = ctx.Err()
		case <-time.After(10 * time.Millisecond):
			err = prepareWorkspace(ctx, db)
		}
	}
	if err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

func commit(ctx context.Context, dir string, op operation, e event, guest *submission, limit error) (int64, bool, error) {
	if err := os.MkdirAll(dir, 0700); err != nil {
		return 0, false, err
	}
	db, err := openDB(ctx, dir)
	if err != nil {
		return 0, false, err
	}
	defer db.Close()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return 0, false, err
	}
	defer tx.Rollback()

	seq, added, err := appendEvent(ctx, tx, dir, op, e, guest, limit, nil)
	if err != nil || !added {
		return seq, false, err
	}
	err = tx.Commit()
	return seq, err == nil, err
}

// Generated assets are staged in memory until the entire edit and reply validate.
func appendEvent(ctx context.Context, tx *sql.Tx, dir string, op operation, e event, guest *submission, limit error, generated map[string]string) (int64, bool, error) {
	// Lost replies must be replayed before comparing versions or applying a move.
	var seq int64
	var digest string
	err := tx.QueryRowContext(ctx, "SELECT seq,digest FROM events WHERE operation=?", op.ID).Scan(&seq, &digest)
	if err == nil {
		if guest != nil {
			receipt, err := guest.receipt(ctx, tx, seq)
			return receipt, false, err
		}
		if digest != e.Digest {
			return 0, false, errConflict
		}
		return seq, false, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return 0, false, err
	}
	if limit != nil {
		return 0, false, limit
	}
	if err := tx.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM events").Scan(&seq); err != nil {
		return 0, false, err
	}
	if *op.Seed != (seq == 0) || seq == math.MaxInt64 {
		return 0, false, errConflict
	}
	if guest != nil {
		if err := guest.validate(ctx, tx, op); err != nil {
			return 0, false, err
		}
	}
	if err := op.apply(ctx, tx, dir, generated); err != nil {
		return 0, false, err
	}
	seq++
	_, err = tx.ExecContext(ctx, "INSERT INTO events(seq,operation,digest,payload) VALUES(?,?,?,?)",
		seq, op.ID, e.Digest, e.Payload)
	if err != nil {
		return 0, false, err
	}
	if err := indexProjections(ctx, tx, op, seq, guest); err != nil {
		return 0, false, err
	}
	if guest != nil {
		seq, err = guest.receipt(ctx, tx, seq)
		if err != nil {
			return 0, false, err
		}
	}
	return seq, true, nil
}

func existingDB(ctx context.Context, dir string) (*sql.DB, error) {
	if _, err := os.Stat(filepath.Join(dir, "workspace.sqlite")); err != nil {
		return nil, err
	}
	return openDB(ctx, dir)
}

// An asset upload or failed first operation can leave an unpublished workspace.
func published(ctx context.Context, dir string) (bool, error) {
	db, err := existingDB(ctx, dir)
	if errors.Is(err, os.ErrNotExist) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	defer db.Close()
	var exists bool
	err = db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM events)").Scan(&exists)
	return exists, err
}

func readPage(ctx context.Context, dir string, after int64) (page, error) {
	var batch page
	db, err := existingDB(ctx, dir)
	if errors.Is(err, os.ErrNotExist) {
		if after > 0 {
			return batch, errConflict
		}
		return batch, nil
	}
	if err != nil {
		return batch, err
	}
	defer db.Close()
	var latest int64
	if err := db.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM events").Scan(&latest); err != nil {
		return batch, err
	}
	if after > latest {
		return batch, errConflict
	}
	// Entries are immutable. Pin the prefix while newer writers append.
	result, err := db.QueryContext(ctx, "SELECT seq,payload,digest FROM events WHERE seq>? AND seq<=? ORDER BY seq LIMIT 64", after, latest)
	if err != nil {
		return batch, err
	}
	defer result.Close()
	const pageBytes = 2 << 20
	total := 0
	for result.Next() {
		var e event
		if err := result.Scan(&e.Seq, &e.Payload, &e.Digest); err != nil {
			return batch, err
		}
		if len(e.Payload) > maxPayload || e.Seq-after != 1 {
			return batch, errors.New("invalid event log")
		}
		if total > 0 && len(e.Payload) > pageBytes-total {
			break
		}
		batch.Events = append(batch.Events, e)
		total += len(e.Payload)
		after = e.Seq
		if total >= pageBytes {
			break
		}
	}
	batch.HasMore = after < latest
	return batch, result.Err()
}
