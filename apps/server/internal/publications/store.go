// Package publications stores immutable web copies separately from collaborative changes.
package publications

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

const schema = `
CREATE TABLE IF NOT EXISTS web_publications (
    author TEXT NOT NULL, document TEXT NOT NULL,
    token TEXT NOT NULL UNIQUE CHECK(length(token)=64),
    version TEXT NOT NULL CHECK(length(version)=32),
    password BLOB CHECK(password IS NULL OR length(password)=48),
    expires_at INTEGER NOT NULL CHECK(expires_at>=0),
    published_at INTEGER NOT NULL,
    snapshot BLOB NOT NULL CHECK(length(snapshot)>0),
    PRIMARY KEY(author,document)
) STRICT;
CREATE INDEX IF NOT EXISTS web_expiration ON web_publications(expires_at) WHERE expires_at>0;
CREATE TRIGGER IF NOT EXISTS retire_deleted_document AFTER DELETE ON entries
BEGIN
    DELETE FROM web_publications WHERE author='' AND document=OLD.id;
END;`

type Record struct {
	Token, Version         string
	Password               []byte
	ExpiresAt, PublishedAt int64
	Snapshot               []byte
	Size                   int64
}

type queryer interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}

func exists(ctx context.Context, q queryer) (bool, error) {
	var found bool
	err := q.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='web_publications')`).Scan(&found)
	return found, err
}

// A route disappears at trash time, before the workspace database can be
// cleaned. Reclaim retired and expired copies on access and quota reconstruction.
func Prune(ctx context.Context, db *sql.DB, retired bool) (int64, error) {
	if ok, err := exists(ctx, db); err != nil || !ok {
		return 0, err
	}
	var condition string
	var params []any
	if !retired {
		condition = " WHERE expires_at>0 AND expires_at<=?"
		params = []any{time.Now().Unix()}
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	var freed int64
	if err := tx.QueryRowContext(ctx, "SELECT coalesce(sum(length(snapshot)),0) FROM web_publications"+condition, params...).Scan(&freed); err != nil {
		return 0, err
	}
	if freed == 0 {
		return 0, nil
	}
	if _, err := tx.ExecContext(ctx, "DELETE FROM web_publications"+condition, params...); err != nil {
		return 0, err
	}
	return freed, tx.Commit()
}

func Size(ctx context.Context, db *sql.DB) (int64, error) {
	var size int64
	if ok, err := exists(ctx, db); err != nil || !ok {
		return 0, err
	}
	err := db.QueryRowContext(ctx, `SELECT coalesce(sum(length(snapshot)),0) FROM web_publications`).Scan(&size)
	return size, err
}

func lookup(ctx context.Context, q queryer, where string, args ...any) (Record, error) {
	if ok, err := exists(ctx, q); err != nil {
		return Record{}, err
	} else if !ok {
		return Record{}, sql.ErrNoRows
	}
	var item Record
	err := q.QueryRowContext(ctx, `SELECT token,version,password,expires_at,published_at,length(snapshot),
        CASE WHEN ? THEN snapshot END FROM web_publications WHERE `+where, args...).Scan(
		&item.Token, &item.Version, &item.Password, &item.ExpiresAt, &item.PublishedAt, &item.Size, &item.Snapshot)
	return item, err
}

func Read(ctx context.Context, db *sql.DB, token string, now int64, content bool) (Record, error) {
	return lookup(ctx, db, `token=? AND (expires_at=0 OR expires_at>?)`, content, token, now)
}

func Current(ctx context.Context, tx *sql.Tx, author, document string, content bool) (Record, error) {
	item, err := lookup(ctx, tx, "author=? AND document=?", content, author, document)
	if errors.Is(err, sql.ErrNoRows) {
		return Record{}, nil
	}
	return item, err
}

// Replace content only on an explicit create or update. Settings never read the snapshot.
func Save(ctx context.Context, tx *sql.Tx, author, document string, r Record) error {
	if r.Snapshot == nil {
		_, err := tx.ExecContext(ctx, `UPDATE web_publications SET version=?,password=?,expires_at=?
            WHERE author=? AND document=?`, r.Version, r.Password, r.ExpiresAt, author, document)
		return err
	}
	if _, err := tx.ExecContext(ctx, schema); err != nil {
		return err
	}
	_, err := tx.ExecContext(ctx, `INSERT INTO web_publications
        (author,document,token,version,password,expires_at,published_at,snapshot) VALUES (?,?,?,?,?,?,?,?)
        ON CONFLICT(author,document) DO UPDATE SET token=excluded.token,version=excluded.version,
        password=excluded.password,expires_at=excluded.expires_at,published_at=excluded.published_at,
        snapshot=excluded.snapshot`, author, document, r.Token, r.Version, r.Password, r.ExpiresAt, r.PublishedAt, r.Snapshot)
	return err
}

// Remove and account for a private tab's copy in the same transaction that closes it.
func Remove(ctx context.Context, tx *sql.Tx, author, document string) (int64, error) {
	if ok, err := exists(ctx, tx); err != nil || !ok {
		return 0, err
	}
	var size int64
	err := tx.QueryRowContext(ctx, `DELETE FROM web_publications WHERE author=? AND document=?
        RETURNING length(snapshot)`, author, document).Scan(&size)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	return size, err
}

// ActiveVersions omits tokens, passwords and content. Each create, update and
// settings change rotates the version, even if the public count is unchanged.
func ActiveVersions(ctx context.Context, db *sql.DB, now int64) (versions string, active, private int, err error) {
	if ok, e := exists(ctx, db); e != nil || !ok {
		return "", 0, 0, e
	}
	err = db.QueryRowContext(ctx, `SELECT coalesce(group_concat(version,'' ORDER BY version),''),count(*),count(*) FILTER(WHERE author<>'')
 FROM web_publications WHERE expires_at=0 OR expires_at>?`, now).Scan(&versions, &active, &private)
	return
}
