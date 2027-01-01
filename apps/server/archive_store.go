package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"path/filepath"

	"r6/server/internal/canonical"
	"r6/server/internal/catalog"
)

// Retired entry IDs must stay reserved after purge. Reusing a document ID
// could otherwise attach its old comments and pending edits to a new page.
const archiveSchema = `
 CREATE TABLE IF NOT EXISTS archive_roots (
 id TEXT PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL, parent TEXT NOT NULL,
 n INTEGER NOT NULL CHECK(n>0), detail TEXT NOT NULL, digest TEXT NOT NULL, snapshot BLOB NOT NULL
 ) STRICT;
 CREATE TABLE IF NOT EXISTS archive_paths (id TEXT PRIMARY KEY,path TEXT NOT NULL) STRICT;
 CREATE TRIGGER IF NOT EXISTS remove_archive_path AFTER DELETE ON archive_roots
 BEGIN DELETE FROM archive_paths WHERE id=OLD.id; END;
 CREATE TABLE IF NOT EXISTS archive_entries (id TEXT PRIMARY KEY,root TEXT NOT NULL) STRICT;
 CREATE INDEX IF NOT EXISTS archive_by_root ON archive_entries(root);
 CREATE TABLE IF NOT EXISTS archive_rows (id TEXT PRIMARY KEY,root TEXT NOT NULL) STRICT;
 CREATE INDEX IF NOT EXISTS archived_rows_by_root ON archive_rows(root);
 CREATE TRIGGER IF NOT EXISTS reserve_archived_entry BEFORE INSERT ON entries
 WHEN EXISTS(SELECT 1 FROM archive_entries WHERE id=NEW.id) BEGIN SELECT RAISE(IGNORE); END;
 CREATE TRIGGER IF NOT EXISTS reserve_archived_row BEFORE INSERT ON rows
 WHEN EXISTS(SELECT 1 FROM archive_rows WHERE id=NEW.id) BEGIN SELECT RAISE(IGNORE); END;`

func archiveBytes(ctx context.Context, db *sql.DB) (int64, error) {
	if ok, err := archiveTable(ctx, db, "archive_roots"); err != nil || !ok {
		return 0, err
	}
	var size int64
	err := db.QueryRowContext(ctx, "SELECT coalesce(sum(length(snapshot)),0) FROM archive_roots").Scan(&size)
	return size, err
}

func archiveDetail(space, number int64, detail string) string {
	return fmt.Sprintf("보관 번호 #%d-%d · %s", space, number, detail)
}

func (s *server) storedArchiveReview(ctx context.Context, user string, ws catalog.Workspace) (string, catalog.ArchiveAccess, error) {
	audience, err := s.catalog.RestoreAudience(ctx, ws.ID)
	if err != nil {
		return "", audience, err
	}
	token, err := archiveToken(user, ws.ID, ws.Revision, audience.Roster)
	return token, audience, err
}

func (s *server) visitStoredArchive(ctx context.Context, db *sql.DB, user string, ws catalog.Workspace, emit func(archiveItem) error) error {
	if ok, err := archiveTable(ctx, db, "archive_roots"); err != nil || !ok {
		return err
	}
	review, access, err := s.storedArchiveReview(ctx, user, ws)
	if err != nil {
		return err
	}
	// Older workspaces have no path table. Never parse a user-controlled title out of detail.
	query := "SELECT id,kind,name,parent,n,detail,digest,rowid,'' FROM archive_roots ORDER BY rowid"
	if ok, err := archiveTable(ctx, db, "archive_paths"); err != nil {
		return err
	} else if ok {
		query = `SELECT r.id,r.kind,r.name,r.parent,r.n,r.detail,r.digest,r.rowid,coalesce(p.path,'')
 FROM archive_roots r LEFT JOIN archive_paths p ON p.id=r.id ORDER BY r.rowid`
	}
	rows, err := db.QueryContext(ctx, query)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var digest string
		var number int64
		item := archiveItem{Workspace: ws.ID, Org: ws.OrganizationID}
		if err := rows.Scan(&item.ID, &item.Kind, &item.Name, &item.Parent, &item.Count, &item.Detail, &digest, &number, &item.Path); err != nil {
			return err
		}
		if item.Count <= 0 || item.Count > maxEntries {
			return errTooLarge
		}
		item.Team = access.Team
		item.External = access.External
		item.ImpactKnown = true
		if item.Path == "" {
			item.Path = ws.Name
			if item.Parent != "" {
				item.Path += " › …"
			}
		}
		item.RestoreCount = item.Count
		item.Detail = archiveDetail(ws.RegistrationOrder, number, item.Detail)
		item.Token, err = archiveToken(review, item.ID, digest)
		if err != nil {
			return err
		}
		if err := emit(item); err != nil {
			return err
		}
	}
	return rows.Err()
}

func (s *server) storeArchive(ctx context.Context, db *sql.DB, ws catalog.Workspace, p archivePlan) error {
	saved, removed, err := p.snapshot(ctx, db)
	if err != nil {
		return err
	}
	size := int64(len(saved) + len(removed)) // Each event is bounded by maxPayload.
	release, err := s.reserveBytes(ctx, ws.OrganizationID, size)
	if err != nil {
		return err
	}
	var committed int64
	defer func() { release(committed) }()

	// The short-lived workspace connection owns both the change stream and
	// the grant revocation, so a failed statement rolls back both mutations.
	if _, err = db.ExecContext(ctx, "ATTACH DATABASE ? AS directory", filepath.Join(s.root, "catalog.sqlite")); err != nil {
		return err
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.ExecContext(ctx, archiveSchema); err != nil {
		return err
	}
	item := p.item
	if err = requireChange(tx.ExecContext(ctx, `INSERT INTO archive_roots VALUES(?,?,?,?,?,?,?,?)`,
		item.ID, item.Kind, item.Name, item.Parent, item.Count, item.Detail, contentHash(saved), saved)); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO archive_paths VALUES(?,?)", item.ID, item.Path); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, `INSERT INTO archive_entries SELECT value,? FROM json_each(?)`, item.ID, p.idsJSON); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, `INSERT INTO archive_rows SELECT id,? FROM rows WHERE document IN (SELECT value FROM json_each(?))`, item.ID, p.idsJSON); err != nil {
		return err
	}
	freed, err := archiveReleasedBytes(ctx, tx, p.idsJSON)
	if err != nil {
		return err
	}
	if err = cancelArchivedWork(ctx, tx, p.idsJSON); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, `DELETE FROM directory.grants WHERE workspace_id=? AND document IN (SELECT value FROM json_each(?))`, ws.ID, p.idsJSON); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, `DELETE FROM projections WHERE document IN (SELECT value FROM json_each(?))`, p.idsJSON); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, `DELETE FROM rows WHERE document IN (SELECT value FROM json_each(?))`, p.idsJSON); err != nil {
		return err
	}
	for _, id := range p.ids {
		if err = requireChange(tx.ExecContext(ctx, "DELETE FROM entries WHERE id=? AND version=?", id, p.entries[id].Base)); err != nil {
			return err
		}
	}
	if _, err = checkEntries(ctx, tx); err != nil {
		return err
	}
	if err = requireChange(tx.ExecContext(ctx, `INSERT INTO events(operation,digest,payload) VALUES(json_extract(?1,'$.operation'),?2,?1)`, string(removed), contentHash(removed))); err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	committed = size - freed
	for _, id := range p.ids {
		if p.entries[id].Kind == "document" {
			s.presence.remove(ws.ID, "", id)
		}
	}
	s.notifyWorkspace(filepath.Join(s.root, ws.ID))
	return nil
}

func (s *server) consumeArchive(ctx context.Context, db *sql.DB, user string, ws catalog.Workspace, in archiveRequest) error {
	if ok, err := archiveTable(ctx, db, "archive_roots"); err != nil {
		return err
	} else if !ok {
		return sql.ErrNoRows
	}
	var digest string
	var saved []byte
	if err := db.QueryRowContext(ctx, "SELECT digest,snapshot FROM archive_roots WHERE id=?", in.ID).Scan(&digest, &saved); err != nil {
		return err
	}
	review, _, err := s.storedArchiveReview(ctx, user, ws)
	if err != nil {
		return err
	}
	token, err := archiveToken(review, in.ID, digest)
	if err != nil {
		return err
	}
	if token != in.Token || contentHash(saved) != digest {
		return errConflict
	}
	var op operation
	var raw []byte
	if in.Action == archiveRestore {
		op, err = parse(saved, ws.ID)
		if err != nil {
			return err
		}
		if len(op.Changes) == 0 || op.Changes[0].ID != in.ID {
			return errConflict
		}
		if err = restoreDestination(ctx, db, &op.Changes[0], in); err != nil {
			return err
		}
		if err = restoreLinks(ctx, db, op); err != nil {
			return err
		}
		raw, err = encodeOperation(op)
		if err != nil {
			return err
		}
	}
	growth := int64(len(raw)) - int64(len(saved))
	release, err := s.reserveBytes(ctx, ws.OrganizationID, max(growth, 0))
	if err != nil {
		return err
	}
	var committed int64
	defer func() { release(committed) }()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = requireChange(tx.ExecContext(ctx, "DELETE FROM archive_roots WHERE id=? AND digest=?", in.ID, digest)); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM archive_rows WHERE root=?", in.ID); err != nil {
		return err
	}
	dir := filepath.Join(s.root, ws.ID)
	if in.Action == archiveRestore {
		if _, err = tx.ExecContext(ctx, "DELETE FROM archive_entries WHERE root=?", in.ID); err != nil {
			return err
		}
		_, added, err := appendEvent(ctx, tx, dir, op, eventFor(raw), nil, nil, nil)
		if err != nil {
			return err
		}
		if !added {
			return errConflict
		}
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	committed = growth
	if in.Action == archiveRestore {
		s.notifyChange(dir, op)
	}
	return nil
}

func restoreDestination(ctx context.Context, db *sql.DB, entry *change, in archiveRequest) error {
	if in.Name != "" {
		if !validEntryName(in.Name) {
			return errInvalid
		}
		entry.Name = canonical.NFC(in.Name)
	}
	switch in.Parent {
	case "":
	case "/":
		entry.Parent = nil
	default:
		if !validEntryName(in.Parent) {
			return archiveConflict("archive-parent")
		}
		var id string
		var n int
		err := db.QueryRowContext(ctx, "SELECT coalesce(min(id),''),count(*) FROM entries WHERE name=? AND kind='folder'", canonical.NFC(in.Parent)).Scan(&id, &n)
		if err != nil {
			return err
		}
		if n != 1 {
			return archiveConflict("archive-parent")
		}
		entry.Parent = &id
	}
	if entry.Parent != nil {
		var id string
		err := db.QueryRowContext(ctx, "SELECT id FROM entries WHERE id=? AND kind='folder'", entry.Parent).Scan(&id)
		if errors.Is(err, sql.ErrNoRows) {
			return archiveConflict("archive-parent")
		}
		if err != nil {
			return err
		}
	}
	var duplicate bool
	if err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM entries WHERE parent IS ? AND name=?)", entry.Parent, entry.Name).Scan(&duplicate); err != nil {
		return err
	}
	if duplicate {
		return archiveConflict("archive-name")
	}
	return nil
}

// Called under workspaceWrites. In-flight asset uploads can outlive their
// initial read lock, so never drop an accounting record with a reservation.
func (s *server) purgeWorkspace(ctx context.Context, user string, ws catalog.Workspace) error {
	s.quota.mu.Lock()
	defer s.quota.mu.Unlock()
	if u := s.quota.usage[ws.OrganizationID]; u != nil && u.pending != 0 {
		return errConflict
	}
	if err := s.catalog.PurgeWorkspace(ctx, user, ws); err != nil {
		return err
	}
	delete(s.quota.usage, ws.OrganizationID)
	return nil
}
