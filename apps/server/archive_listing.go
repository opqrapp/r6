package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"r6/server/internal/catalog"
)

func (s *server) archiveDB(ctx context.Context, user string, ws catalog.Workspace) (*sql.DB, error) {
	if !uuid.MatchString(ws.ID) || ws.ID != ws.SourceID {
		return nil, errInvalid
	}
	if s.localOnly {
		if ws.RegisteredBy != user {
			return nil, sql.ErrNoRows
		}
		return nil, nil
	}
	db, err := existingDB(ctx, filepath.Join(s.root, ws.ID))
	if errors.Is(err, os.ErrNotExist) {
		return nil, sql.ErrNoRows
	}
	if err != nil {
		return nil, err
	}
	var published bool
	err = db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM events)").Scan(&published)
	if err != nil || !published {
		db.Close()
		if err == nil {
			err = sql.ErrNoRows
		}
		return nil, err
	}
	return db, nil
}

func (s *server) listArchive(ctx context.Context, user string, action archiveAction, emit func(archiveItem) error) error {
	if action == archiveRetired {
		return s.catalog.VisitRetiredWorkspaces(ctx, user, func(id string) error { return emit(archiveItem{Workspace: id}) })
	}
	if action == archivePrivate && s.localOnly {
		return nil
	}
	var cursor catalog.WorkspaceCursor
	for {
		spaces, err := s.catalog.Candidates(ctx, user, "", cursor)
		if err != nil {
			return err
		}
		more := len(spaces) > catalog.PageSize
		if more {
			spaces = spaces[:catalog.PageSize]
		}
		for _, ws := range spaces {
			if ws.DocumentID != "" || ws.SourceID != ws.ID {
				continue
			}
			if action == archivePrivate && ws.Deleted || action == archiveList && !ws.CanManage {
				continue
			}
			db, err := s.archiveDB(ctx, user, ws)
			if errors.Is(err, sql.ErrNoRows) {
				continue
			}
			if err != nil {
				return err
			}
			switch {
			case ws.Deleted:
				var item archiveItem
				item, err = s.spaceArchiveItem(ctx, db, user, ws)
				if err == nil {
					err = emit(item)
				}
			case action == archivePrivate:
				err = visitPrivateArchive(ctx, db, user, ws, emit)
			case db != nil:
				err = s.visitStoredArchive(ctx, db, user, ws, emit)
			}
			if db != nil {
				db.Close()
			}
			if err != nil {
				return err
			}
		}
		if !more {
			return nil
		}
		last := spaces[len(spaces)-1]
		cursor = catalog.WorkspaceCursor{RegistrationOrder: last.RegistrationOrder}
		if last.DocumentID != "" {
			cursor.Alias = last.ID
		}
	}
}

func archiveToken(parts ...any) (string, error) {
	raw, err := json.Marshal(parts, json.Deterministic(true))
	if err != nil {
		return "", err
	}
	return contentHash(raw), nil
}

func (s *server) spaceArchiveItem(ctx context.Context, db *sql.DB, user string, ws catalog.Workspace) (archiveItem, error) {
	item := archiveItem{Workspace: ws.ID, Org: ws.OrganizationID, Kind: "workspace", Name: ws.Name, Count: 1, RestoreCount: 1, Detail: "이 Mac의 로컬 사본을 확인하세요."}
	var seq, comments int64
	var publications, views string
	var stored archiveSummary
	if db != nil {
		var folders, documents, files int
		err := db.QueryRowContext(ctx, `SELECT count(*) FILTER(WHERE kind='folder'),count(*) FILTER(WHERE kind='document'),
    count(*) FILTER(WHERE kind='file'),(SELECT coalesce(max(seq),0) FROM events) FROM entries`).Scan(&folders, &documents, &files, &seq)
		if err != nil {
			return item, err
		}
		if exists, err := archiveTable(ctx, db, "comment_events"); err != nil {
			return item, err
		} else if exists {
			if err = db.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM comment_events").Scan(&comments); err != nil {
				return item, err
			}
		}
		if exists, err := archiveTable(ctx, db, "web_publications"); err != nil {
			return item, err
		} else if exists {
			if err = db.QueryRowContext(ctx, "SELECT count(*),json_group_array(json_array(token,version) ORDER BY token) FROM web_publications").Scan(&item.Published, &publications); err != nil {
				return item, err
			}
		}
		if err = db.QueryRowContext(ctx, `SELECT json_group_array(json_array(p.id,p.document) ORDER BY p.id)
  FROM projections p JOIN entries e ON e.id=p.document WHERE e.kind='document'`).Scan(&views); err != nil {
			return item, err
		}
		item.Shared, err = s.catalog.ArchiveShareCount(ctx, ws.ID, views)
		if err != nil {
			return item, err
		}
		stored, err = summarizeArchive(ctx, db)
		if err != nil {
			return item, err
		}
		item.RestoreCount = 1 + folders + documents + files
		item.Count = item.RestoreCount + stored.Entries
		item.Nested = stored.Roots
		item.Detail = fmt.Sprintf("컬렉션 %d개 · 문서 %d개 · 파일 %d개 · 별도 보관 %d개%s (하위 포함 %d개)", folders, documents, files, stored.Roots, archiveTitles(stored.Titles, stored.Roots), stored.Entries)
	}
	if ws.Deleted {
		item.Detail = fmt.Sprintf("보관 번호 #%d · %s", ws.RegistrationOrder, item.Detail)
	}
	audience, err := s.catalog.ArchiveAudience(ctx, ws.ID, "[]")
	if err != nil {
		return item, err
	}
	item.ImpactKnown = true
	item.Team = audience.Team
	item.Token, err = archiveToken(user, ws.ID, ws.Revision, ws.Deleted, seq, comments, publications, stored, audience.Roster, views)
	return item, err
}

// The caller holds workspaceWrites through UpdateWorkspace. A repeated PATCH
// still delegates revision and idempotency checks to the catalog.
func (s *server) checkWorkspaceArchive(ctx context.Context, user, id, token string, deleted bool) error {
	ws, err := s.catalog.ArchiveWorkspace(ctx, user, id)
	if err != nil {
		return err
	}
	if !ws.CanManage {
		return sql.ErrNoRows
	}
	if ws.Deleted == deleted {
		return nil
	}
	db, err := s.archiveDB(ctx, user, ws)
	if err != nil {
		return err
	}
	if db != nil {
		defer db.Close()
	}
	item, err := s.spaceArchiveItem(ctx, db, user, ws)
	if err != nil {
		return err
	}
	if item.Token != token {
		return errConflict
	}
	return nil
}
