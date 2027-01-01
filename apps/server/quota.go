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
	"r6/server/internal/privatetabs"
	"r6/server/internal/publications"
)

const (
	maxOrganizationBytes int64 = 10 << 30
	minDiskBytes         int64 = 512 << 20
)

var errStorage = errors.New("storage-limit")

// The service holds the exclusive writer lock. Reconstruct logical storage
// from events, private snapshots and assets on first access, including orphan uploads.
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
	if ws.Role == "viewer" {
		return nil, errReadOnly
	}
	return s.reserveBytes(r.Context(), ws.OrganizationID, size)
}

func (s *server) reserveBytes(ctx context.Context, org string, size int64) (func(int64), error) {
	_, release, err := s.reserveRange(ctx, org, size, size)
	return release, err
}

// A replacement can reserve less than its full size if the transaction
// checks its actual growth against the returned budget before committing.
func (s *server) reserveRange(ctx context.Context, org string, minimum, size int64) (int64, func(int64), error) {
	q := &s.quota
	q.mu.Lock()
	defer q.mu.Unlock()
	if minimum < 0 || size < minimum || size > maxAsset {
		return 0, nil, errTooLarge
	}
	if q.usage == nil {
		q.usage = make(map[string]*usage)
	}
	u := q.usage[org]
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
		used, err := s.countBytes(ctx, org)
		if err != nil {
			return 0, nil, err
		}
		u = &usage{used: used}
		q.usage[org] = u
	}
	size = min(size, maxOrganizationBytes-u.used)
	if size < minimum {
		return 0, nil, errStorage
	}
	var stat syscall.Statfs_t
	if err := syscall.Statfs(s.root, &stat); err != nil {
		return 0, nil, err
	}
	fits := func(n int64) bool {
		return stat.Bsize > 0 && uint64(stat.Bavail) > uint64(minDiskBytes+q.reserved+n)/uint64(stat.Bsize)
	}
	if !fits(size) {
		if !fits(minimum) {
			return 0, nil, errStorage
		}
		size = minimum
	}
	q.reserved += size
	u.used += size
	u.pending++
	return size, func(committed int64) {
		q.mu.Lock()
		defer q.mu.Unlock()
		q.reserved -= size
		u.pending--
		u.used -= size - committed
	}, nil
}

// The caller holds the sharing lock while reconstructing usage. A process
// stop between the catalog commit and workspace cleanup may leave private
// streams with no matching grant. Never charge for or extend those streams.
func (s *server) countBytes(ctx context.Context, org string) (int64, error) {
	ids, err := s.catalog.WorkspaceProjections(ctx, org)
	if err != nil {
		return 0, err
	}
	return s.countWorkspaceBytes(ctx, ids)
}

func (s *server) countWorkspaceBytes(ctx context.Context, ids map[string]string) (int64, error) {
	var used int64
	for id, aliases := range ids {
		if !uuid.MatchString(id) {
			return 0, errInvalid
		}
		dir := filepath.Join(s.root, id)
		db, err := existingDB(ctx, dir)
		if err == nil {
			_, err := db.ExecContext(ctx, `DELETE FROM projections
                WHERE id NOT IN (SELECT value FROM json_each(?))`, aliases)
			if err != nil {
				db.Close()
				return 0, err
			}
			archive, err := archiveBytes(ctx, db)
			if err != nil {
				db.Close()
				return 0, err
			}
			if archive < 0 || archive > maxOrganizationBytes-used {
				db.Close()
				return 0, errStorage
			}
			used += archive
			private, err := privatetabs.Size(ctx, db)
			if err != nil {
				db.Close()
				return 0, err
			}
			if private < 0 || private > maxOrganizationBytes-used {
				db.Close()
				return 0, errStorage
			}
			used += private
			receipts, err := transferBytes(ctx, db)
			if err != nil {
				db.Close()
				return 0, err
			}
			if receipts < 0 || receipts > maxOrganizationBytes-used {
				db.Close()
				return 0, errStorage
			}
			used += receipts
			route, err := s.catalog.PublicRoute(ctx, id, false)
			if err == nil {
				_, err = publications.Prune(ctx, db, route == "")
			}
			if err != nil {
				db.Close()
				return 0, err
			}
			copies, err := publications.Size(ctx, db)
			if err != nil {
				db.Close()
				return 0, err
			}
			if copies < 0 || copies > maxOrganizationBytes-used {
				db.Close()
				return 0, errStorage
			}
			used += copies
			discussions, err := comments.Size(ctx, db)
			var events int64
			if err == nil {
				err = db.QueryRowContext(ctx, `SELECT (SELECT coalesce(sum(octet_length(payload)),0) FROM events) +
                    (SELECT coalesce(sum(octet_length(body)),0) FROM projected_events)`).Scan(&events)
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
		if err := countPersonalAssets(ctx, filepath.Join(dir, "private-assets"), &used); err != nil {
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

func countPersonalAssets(ctx context.Context, root string, used *int64) error {
	dir, err := os.Open(root)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer dir.Close()
	for {
		entries, err := dir.ReadDir(128)
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		for _, scope := range entries {
			if !scope.IsDir() || !hash.MatchString(scope.Name()) {
				return errStorage
			}
			if err := countAssets(ctx, filepath.Join(root, scope.Name()), used); err != nil {
				return err
			}
		}
	}
}
