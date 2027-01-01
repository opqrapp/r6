package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
)

type objectStore interface {
	Put(context.Context, string, io.ReadSeeker, int64, string) error
	Get(context.Context, string, io.Writer, int64, string) error
}

var errObjectUnavailable = errors.New("attachment storage unavailable")

func workspaceKey(space, digest string) string {
	return "assets/" + space + "/" + digest
}

// Only a completed PUT can be followed by publication of the local name.
// The local copy remains available for offline backups and existing readers.
func (s *server) persistObject(ctx context.Context, key, path string, size int64) error {
	if s.objects == nil {
		return nil
	}
	digest := filepath.Base(key)
	if !hash.MatchString(digest) || size < 0 || size > maxAsset {
		return errInvalid
	}
	if err := checkAssetFile(path, size); err != nil {
		return err
	}
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	h := sha256.New()
	n, err := io.Copy(h, io.LimitReader(f, size+1))
	if err != nil {
		return err
	}
	if n != size || hex.EncodeToString(h.Sum(nil)) != digest {
		return errMissing
	}
	if _, err := f.Seek(0, io.SeekStart); err != nil {
		return err
	}
	if err := s.objects.Put(ctx, key, f, size, digest); err != nil {
		return errObjectUnavailable
	}
	return nil
}

// A failed transfer can leave a remote object without a local commit.
// The caller must prove a committed reference before asking for a repair.
func (s *server) restoreObject(ctx context.Context, key, path string, size int64) error {
	if s.objects == nil {
		return os.ErrNotExist
	}
	digest := filepath.Base(path)
	if !hash.MatchString(digest) || !strings.HasSuffix(key, "/"+digest) || size < 0 || size > maxAsset {
		return errInvalid
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(dir, ".upload-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	err = s.objects.Get(ctx, key, f, size, digest)
	if err != nil {
		f.Close()
		return errObjectUnavailable
	}
	if err = errors.Join(f.Sync(), f.Close()); err != nil {
		return err
	}
	// A corrupt file may already exist. Replace its name only after verifying
	// the complete R2 response, without disturbing earlier readers.
	return os.Rename(f.Name(), path)
}
