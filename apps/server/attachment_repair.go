package main

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"syscall"
)

// Hold the verified descriptor through the response. A same-size disk error
// must not silently change an attachment or an already published edition.
func openVerified(path string, size int64) (*os.File, error) {
	f, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, err
	}
	info, err := f.Stat()
	if err == nil && (!info.Mode().IsRegular() || info.Size() > maxAsset || size >= 0 && size != info.Size()) {
		err = errMissing
	}
	if err == nil {
		h := sha256.New()
		var n int64
		n, err = io.Copy(h, io.LimitReader(f, maxAsset+1))
		if err == nil && (n != info.Size() || hex.EncodeToString(h.Sum(nil)) != filepath.Base(path)) {
			err = errMissing
		}
	}
	if err == nil {
		_, err = f.Seek(0, io.SeekStart)
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	return f, nil
}

// Construct only after resolving a committed tab, edition, or workspace
// record. The caller first unwinds all database and workspace locks.
type objectRepair struct {
	key, path string
	size      int64
}

func (r *objectRepair) Error() string { return "attachment needs repair" }

func (s *server) openCommitted(key, path string, size int64) (*os.File, error) {
	f, err := openVerified(path, size)
	if s.objects != nil && (errors.Is(err, os.ErrNotExist) || errors.Is(err, errMissing)) {
		return nil, &objectRepair{key, path, size}
	}
	return f, err
}

func (s *server) requireLocal(dir, digest string, size int64) error {
	if !hash.MatchString(digest) || size < 0 || size > maxAsset {
		return errInvalid
	}
	f, err := s.openCommitted(workspaceKey(filepath.Base(dir), digest), filepath.Join(dir, "assets", digest), size)
	if err != nil {
		return err
	}
	return f.Close()
}

func (s *server) repairPending(ctx context.Context, err error) (bool, error) {
	request, ok := errors.AsType[*objectRepair](err)
	if !ok {
		return false, err
	}
	return true, s.restoreObject(ctx, request.key, request.path, request.size)
}

// Retry the authorized operation from the start, including session, membership
// and revision checks. The repair itself grants no access to a response.
func (s *server) withRepairs(ctx context.Context, run func() error) error {
	var last string
	for range maxRows + 1 {
		err := run()
		repair, ok := errors.AsType[*objectRepair](err)
		if !ok {
			return err
		}
		if repair.key == last {
			return errObjectUnavailable
		}
		last = repair.key
		if _, err := s.repairPending(ctx, err); err != nil {
			return err
		}
	}
	return errTooLarge
}

// The caller holds the workspace read lock through both file open and
// reference lookup so it cannot observe a transfer awaiting commit.
func (s *server) workspaceFile(ctx context.Context, path string) (*os.File, error) {
	f, err := openVerified(path, -1)
	if s.objects == nil || !errors.Is(err, os.ErrNotExist) && !errors.Is(err, errMissing) {
		return f, err
	}
	dir, digest := filepath.Dir(filepath.Dir(path)), filepath.Base(path)
	db, err := existingDB(ctx, dir)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	var size int64
	err = db.QueryRowContext(ctx, "SELECT size FROM assets WHERE hash=?", digest).Scan(&size)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, os.ErrNotExist
	}
	if err != nil {
		return nil, err
	}
	return nil, &objectRepair{workspaceKey(filepath.Base(dir), digest), path, size}
}
