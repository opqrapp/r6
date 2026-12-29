package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"os"
	"path/filepath"
	"time"

	"r6/server/internal/publications"
)

type publicPage struct {
	Version, Dir           string
	Password               []byte
	PublishedAt, ExpiresAt int64
	Snapshot               publicationSnapshot
}

func (s *server) publicPage(ctx context.Context, token string, includeContent bool) (publicPage, error) {
	if !hash.MatchString(token) {
		return publicPage{}, sql.ErrNoRows
	}
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	workspace, err := s.catalog.PublicWorkspace(ctx, token[:32])
	if err != nil {
		return publicPage{}, err
	}
	if !uuid.MatchString(workspace) {
		return publicPage{}, sql.ErrNoRows
	}
	dir := filepath.Join(s.root, workspace)
	db, err := existingDB(ctx, dir)
	if errors.Is(err, os.ErrNotExist) {
		return publicPage{}, sql.ErrNoRows
	}
	if err != nil {
		return publicPage{}, err
	}
	defer db.Close()
	record, err := publications.Read(ctx, db, token, time.Now().Unix(), includeContent)
	if err != nil {
		return publicPage{}, err
	}
	page := publicPage{Version: record.Version, Password: record.Password, Dir: dir, PublishedAt: record.PublishedAt, ExpiresAt: record.ExpiresAt}
	if includeContent {
		if err = json.Unmarshal(record.Snapshot, &page.Snapshot); err != nil {
			return publicPage{}, err
		}
	}
	return page, nil
}
