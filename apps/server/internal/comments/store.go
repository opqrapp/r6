package comments

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"math"
	"time"
)

// Additive and optional for existing workspaces. The first successful post
// creates the table in the same transaction without changing document history.
const schema = `
CREATE TABLE IF NOT EXISTS comment_events (
    seq INTEGER PRIMARY KEY CHECK(seq > 0), id TEXT UNIQUE NOT NULL,
    thread TEXT NOT NULL, document TEXT NOT NULL, resolved INTEGER NOT NULL CHECK(resolved IN (0,1)),
    author TEXT NOT NULL, email TEXT NOT NULL, created INTEGER NOT NULL, payload TEXT NOT NULL
) STRICT;
CREATE INDEX IF NOT EXISTS comment_thread ON comment_events(thread, seq)
    WHERE json_type(payload,'$.targetID') IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS comment_deletions ON comment_events(CAST(json_extract(payload,'$.targetID') AS TEXT))
    WHERE json_extract(payload,'$.deleted')=1;
CREATE INDEX IF NOT EXISTS comment_document ON comment_events(document,seq);
CREATE TABLE IF NOT EXISTS projected_comments (
    workspace TEXT NOT NULL REFERENCES projections(id) ON DELETE CASCADE,
    seq INTEGER NOT NULL CHECK(seq>0),
    source_seq INTEGER NOT NULL REFERENCES comment_events(seq),
    replacement_seq INTEGER REFERENCES comment_events(seq) CHECK(replacement_seq>source_seq),
    anchor_visible INTEGER CHECK(anchor_visible IN (0,1)),
    anchor_starts TEXT,
    PRIMARY KEY(workspace,seq), UNIQUE(workspace,source_seq)
) STRICT;
`

type queryer interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}

func available(ctx context.Context, db queryer) (bool, error) {
	var exists bool
	err := db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_schema
		WHERE type='table' AND name='comment_events')`).Scan(&exists)
	return exists, err
}

func Size(ctx context.Context, db *sql.DB) (int64, error) {
	if ok, err := available(ctx, db); err != nil || !ok {
		return 0, err
	}
	var size int64
	err := db.QueryRowContext(ctx, "SELECT coalesce(sum(octet_length(payload)),0) FROM comment_events").Scan(&size)
	return size, err
}

// Only the original message is addressable, never a status change, edit or tombstone.
const liveMessage = `SELECT 1 FROM comment_events m
	WHERE json_type(m.payload,'$.body')='text' AND json_type(m.payload,'$.targetID') IS NULL
	AND NOT EXISTS (SELECT 1 FROM comment_events d
		WHERE json_extract(d.payload,'$.deleted')=1 AND CAST(json_extract(d.payload,'$.targetID') AS TEXT)=m.id)`

// The same immediate transaction as document edits checks anchor ownership.
// A later row removal never deletes its original quote or the conversation.
func (p Post) checkTarget(ctx context.Context, tx *sql.Tx, user string) error {
	if p.Anchor != nil {
		for _, segment := range p.Anchor.Segments {
			var found bool
			if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM rows r
				WHERE r.id=? AND r.document=? AND (NOT ? OR NOT EXISTS (
					SELECT 1 FROM json_each(r.content) p WHERE p.value->>'type'<>'style'
					AND (p.value->>'type'<>'text' OR p.value->>'text'<>'')
				)))`, segment.RowID, p.DocumentID, p.Anchor.EmptyRow).Scan(&found); err != nil {
				return err
			}
			if !found {
				return ErrConflict
			}
		}
		return nil
	}
	var live bool
	if err := tx.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM entries WHERE id=? AND kind='document')", p.DocumentID).Scan(&live); err != nil {
		return err
	}
	if !live {
		return ErrConflict
	}
	if p.TargetID != nil {
		err := tx.QueryRowContext(ctx, "SELECT EXISTS("+liveMessage+
			" AND m.id=? AND m.thread=? AND m.document=? AND m.author=?)",
			*p.TargetID, p.ThreadID, p.DocumentID, user).Scan(&live)
		if err != nil {
			return err
		}
		if !live {
			return ErrConflict
		}
		return nil
	}
	// Edits and deletions preserve the last thread state, even while resolved.
	var document string
	var resolved bool
	err := tx.QueryRowContext(ctx, `SELECT document,resolved,EXISTS(`+liveMessage+` AND m.thread=?)
		FROM comment_events WHERE thread=? AND json_type(payload,'$.targetID') IS NULL
		ORDER BY seq DESC LIMIT 1`, p.ThreadID, p.ThreadID).Scan(&document, &resolved, &live)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrConflict
	}
	if err != nil {
		return err
	}
	if !live || document != p.DocumentID || (resolved && p.Resolved == nil) {
		return ErrConflict
	}
	return nil
}

// Commit accepts a canonical encoding of the validated post. Retries are
// checked before limits and mutable state, but always after authentication.
func (p Post) Commit(ctx context.Context, db *sql.DB, payload, user, email, projection string, limit error, agents map[string]string) (int64, bool, error) {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return 0, false, err
	}
	defer tx.Rollback()
	seq, added, err := p.Append(ctx, tx, payload, user, email, projection, limit, agents)
	if err != nil || !added {
		return seq, false, err
	}
	err = tx.Commit()
	return seq, err == nil, err
}

// Append also lets an approved edit and its reply share one transaction.
func (p Post) Append(ctx context.Context, tx *sql.Tx, payload, user, email, projection string, limit error, agents map[string]string) (int64, bool, error) {
	if _, err := tx.ExecContext(ctx, schema); err != nil {
		return 0, false, err
	}
	var seq int64
	var author, previous string
	err := tx.QueryRowContext(ctx, "SELECT seq,author,payload FROM comment_events WHERE id=?", p.ID).
		Scan(&seq, &author, &previous)
	if err == nil {
		if author != user || previous != payload {
			return 0, false, ErrConflict
		}
		seq, err = receipt(ctx, tx, projection, seq)
		return seq, false, err
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return 0, false, err
	}
	if limit != nil {
		return 0, false, limit
	}
	if err := p.checkTarget(ctx, tx, user); err != nil {
		return 0, false, err
	}
	if err := tx.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM comment_events").Scan(&seq); err != nil {
		return 0, false, err
	}
	if seq == math.MaxInt64 {
		return 0, false, ErrConflict
	}
	seq++
	resolved := p.Resolved != nil && *p.Resolved
	_, err = tx.ExecContext(ctx, `INSERT INTO comment_events
		(seq,id,thread,document,resolved,author,email,created,payload) VALUES(?,?,?,?,?,?,?,?,?)`,
		seq, p.ID, p.ThreadID, p.DocumentID, resolved, user, email, time.Now().Unix(), payload)
	if err != nil {
		return 0, false, err
	}
	if _, err = tx.ExecContext(ctx, `INSERT INTO projected_comments(workspace,seq,source_seq)
		SELECT p.id,1+(SELECT coalesce(max(seq),0) FROM projected_comments WHERE workspace=p.id),?
		FROM projections p WHERE p.document=?`, seq, p.DocumentID); err != nil {
		return 0, false, err
	}
	if err = p.recordRuns(ctx, tx, user, agents); err != nil {
		return 0, false, err
	}
	seq, err = receipt(ctx, tx, projection, seq)
	if err != nil {
		return 0, false, err
	}
	return seq, true, nil
}

func receipt(ctx context.Context, tx *sql.Tx, projection string, seq int64) (int64, error) {
	if projection == "" {
		return seq, nil
	}
	var local int64
	err := tx.QueryRowContext(ctx, "SELECT seq FROM projected_comments WHERE workspace=? AND source_seq=?",
		projection, seq).Scan(&local)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, ErrConflict
	}
	return local, err
}

func Latest(ctx context.Context, db queryer, projection string) (int64, error) {
	if ok, err := available(ctx, db); err != nil || !ok {
		return 0, err
	}
	var latest int64
	var err error
	if projection == "" {
		err = db.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM comment_events").Scan(&latest)
	} else {
		err = db.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM projected_comments WHERE workspace=?", projection).Scan(&latest)
	}
	return latest, err
}

func Read(ctx context.Context, db *sql.DB, after int64, projection string) (Page, error) {
	var page Page
	latest, err := Latest(ctx, db, projection)
	if err != nil {
		return page, err
	}
	if after > latest {
		return page, ErrConflict
	}
	if after == latest {
		return page, nil
	}
	var rows *sql.Rows
	var hasStarts bool
	if projection == "" {
		rows, err = db.QueryContext(ctx, `SELECT seq,author,email,created,payload,NULL,NULL,NULL FROM comment_events
			WHERE seq>? AND seq<=? ORDER BY seq LIMIT ?`, after, latest, pageSize)
	} else {
		hasStarts, err = hasAnchorStarts(ctx, db)
		if err != nil {
			return page, err
		}
		rows, err = db.QueryContext(ctx, projectedPage(hasStarts), projection, after, latest, pageSize)
	}
	if err != nil {
		return page, err
	}
	defer rows.Close()
	for rows.Next() {
		var e Event
		var created int64
		var payload, replacement, offsets []byte
		var visible sql.NullBool
		if err := rows.Scan(&e.Seq, &e.AuthorID, &e.AuthorEmail, &created, &payload, &replacement, &visible, &offsets); err != nil {
			return page, err
		}
		if e.Seq-after != 1 || len(payload) > MaxRequest || json.Unmarshal(payload, &e.Post) != nil {
			return page, errors.New("invalid comment log")
		}
		if err := e.applySnapshot(replacement, visible, offsets); err != nil {
			return page, err
		}
		e.CreatedAt = time.Unix(created, 0).UTC()
		page.Events = append(page.Events, e)
		after = e.Seq
	}
	page.HasMore = after < latest
	if err := rows.Err(); err != nil {
		return page, err
	}
	if len(page.Events) == 0 {
		return page, errors.New("missing comment page")
	}
	return page, nil
}
