package main

import (
	"context"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"syscall"

	"r6/server/internal/comments"
)

const (
	maxOrganizationBytes int64 = 10 << 30
	minDiskBytes         int64 = 512 << 20
)

var errStorage = errors.New("storage-limit")

// The service holds the exclusive writer lock. Reconstruct logical storage
// from immutable events and assets on first access, including orphan uploads.
type quota struct {
	mu       sync.Mutex
	usage    map[string]*usage
	reserved int64
}
type usage struct {
	used    int64
	pending int
}

func (s *server) reserveWrite(r *http.Request, size int64) (func(int64), error) {
	ws, err := s.workspace(r, r.PathValue("workspace"), false)
	if err != nil {
		return nil, err
	}
	q := &s.quota
	q.mu.Lock()
	defer q.mu.Unlock()
	if size < 0 || size > maxAsset {
		return nil, errTooLarge
	}
	if q.usage == nil {
		q.usage = make(map[string]*usage)
	}
	u := q.usage[ws.OrganizationID]
	if u == nil {
		if len(q.usage) >= 512 {
			// Only 128 requests can be active.
			for id, item := range q.usage {
				if item.pending == 0 {
					delete(q.usage, id)
					break
				}
			}
		}
		used, err := s.countBytes(r.Context(), ws.OrganizationID)
		if err != nil {
			return nil, err
		}
		u = &usage{used: used}
		q.usage[ws.OrganizationID] = u
	}
	if size > maxOrganizationBytes-u.used {
		return nil, errStorage
	}
	var stat syscall.Statfs_t
	if err := syscall.Statfs(s.root, &stat); err != nil {
		return nil, err
	}
	if stat.Bsize <= 0 || uint64(stat.Bavail) <= uint64(minDiskBytes+q.reserved+size)/uint64(stat.Bsize) {
		return nil, errStorage
	}
	q.reserved += size
	u.used += size
	u.pending++
	return func(committed int64) {
		q.mu.Lock()
		defer q.mu.Unlock()
		q.reserved -= size
		u.pending--
		u.used -= size - committed
	}, nil
}

func (s *server) countBytes(ctx context.Context, org string) (int64, error) {
	ids, err := s.catalog.WorkspaceIDs(ctx, org)
	if err != nil {
		return 0, err
	}
	var used int64
	for _, id := range ids {
		if !uuid.MatchString(id) {
			return 0, errInvalid
		}
		dir := filepath.Join(s.root, id)
		db, err := existingDB(ctx, dir)
		if err == nil {
			discussions, err := comments.Size(ctx, db)
			var events int64
			if err == nil {
				err = db.QueryRowContext(ctx, "SELECT coalesce(sum(octet_length(payload)),0) FROM events").Scan(&events)
			}
			db.Close()
			if err != nil {
				return 0, err
			}
			if events < 0 || events > maxOrganizationBytes-used {
				return 0, errStorage
			}
			used += events
			if discussions < 0 || discussions > maxOrganizationBytes-used {
				return 0, errStorage
			}
			used += discussions
		} else if !errors.Is(err, os.ErrNotExist) {
			return 0, err
		}
		if err := countAssets(ctx, filepath.Join(dir, "assets"), &used); err != nil {
			return 0, err
		}
	}
	return used, nil
}

func countAssets(ctx context.Context, dir string, used *int64) error {
	f, err := os.Open(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer f.Close()
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		files, err := f.Readdir(128)
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		for _, file := range files {
			if !file.Mode().IsRegular() || file.Size() < 0 || file.Size() > maxOrganizationBytes-*used {
				return errStorage
			}
			*used += file.Size()
		}
	}
}
