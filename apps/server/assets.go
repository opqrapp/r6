package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"

	"r6/server/internal/catalog"
)

func (s *server) assetPath(w http.ResponseWriter, r *http.Request) (catalog.Workspace, string) {
	ws, ok := s.dataWorkspace(w, r)
	if !ok {
		return ws, ""
	}
	id := r.PathValue("hash")
	if !hash.MatchString(id) {
		fault(w, errInvalid)
		return ws, ""
	}
	dir := filepath.Join(s.root, ws.SourceID)
	if ws.DocumentID != "" && r.Method != "PUT" {
		db, err := existingDB(r.Context(), dir)
		if err != nil {
			readFault(w, r, err)
			return ws, ""
		}
		defer db.Close()
		var one int
		if err := db.QueryRowContext(r.Context(), "SELECT 1 FROM projected_references WHERE workspace=? AND reference=?",
			ws.ID, id).Scan(&one); err != nil {
			readFault(w, r, err)
			return ws, ""
		}
	}
	return ws, filepath.Join(dir, "assets", id)
}

var errResponded = errors.New("response already written")

func (s *server) upload(w http.ResponseWriter, r *http.Request) {
	ws, path := s.assetPath(w, r)
	if path == "" {
		return
	}
	if r.ContentLength > maxAsset {
		fail(w, http.StatusRequestEntityTooLarge, "too-large")
		return
	}
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	size := r.ContentLength
	if size < 0 {
		size = maxAsset
	}
	s.workspaceWrites.RLock()
	release, err := s.reserveWrite(r, size)
	s.workspaceWrites.RUnlock()
	if err != nil {
		fault(w, err)
		return
	}
	body := http.MaxBytesReader(w, r.Body, size)
	committed, err := s.storeAsset(w, r, ws, path, body)
	release(committed)
	if errors.Is(err, errResponded) {
		return
	}
	if err != nil {
		fault(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// Stage the complete, verified file before making it visible at its hash.
func stageAsset(path string, src io.Reader) (string, int64, error) {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return "", 0, err
	}
	f, err := os.CreateTemp(dir, ".upload-")
	if err != nil {
		return "", 0, err
	}
	h := sha256.New()
	size, err := io.Copy(io.MultiWriter(f, h), src)
	if err == nil && hex.EncodeToString(h.Sum(nil)) != filepath.Base(path) {
		err = errInvalid
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil || closeErr != nil {
		os.Remove(f.Name())
		return "", 0, errors.Join(err, closeErr)
	}
	return f.Name(), size, nil
}

// Concurrent uploads of the same content count only once.
func linkAsset(temp, path string, size int64) (int64, error) {
	if err := os.Link(temp, path); err != nil {
		if !errors.Is(err, os.ErrExist) {
			return 0, err
		}
		existing, checkErr := openVerified(path, size)
		if checkErr == nil {
			return 0, existing.Close()
		}
		if !errors.Is(checkErr, errMissing) {
			return 0, checkErr
		}
		// The caller has already verified the supplied bytes at this digest.
		return 0, os.Rename(temp, path)
	}
	return size, nil
}

func (s *server) storeAsset(w http.ResponseWriter, r *http.Request, ws catalog.Workspace, path string, src io.Reader) (int64, error) {
	temp, size, err := stageAsset(path, src)
	if err != nil {
		return 0, err
	}
	defer os.Remove(temp)
	if err := s.persistObject(r.Context(), workspaceKey(ws.SourceID, filepath.Base(path)), temp, size); err != nil {
		return 0, err
	}
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	if !s.recheck(w, r) {
		return 0, errResponded
	}
	size, err = linkAsset(temp, path, size)
	if err != nil {
		return 0, err
	}
	if ws.DocumentID != "" {
		// A verified upload proves the guest already has the bytes, including
		// when the source workspace has deduplicated this file before.
		db, err := existingDB(r.Context(), filepath.Join(s.root, ws.SourceID))
		if err != nil {
			return size, err
		}
		defer db.Close()
		_, err = db.ExecContext(r.Context(), "INSERT OR IGNORE INTO projected_references(workspace,reference) VALUES(?,?)",
			ws.ID, filepath.Base(path))
		return size, err
	}
	return size, nil
}

func (s *server) download(w http.ResponseWriter, r *http.Request) {
	// A transfer may be rolling back an attachment whose event failed.
	var f *os.File
	err := s.withRepairs(r.Context(), func() error {
		s.workspaceWrites.RLock()
		defer s.workspaceWrites.RUnlock()
		if s.session(w, r) != current(r) {
			return errResponded
		}
		_, path := s.assetPath(w, r)
		if path == "" {
			return errResponded
		}
		var err error
		f, err = s.workspaceFile(r.Context(), path)
		return err
	})
	if errors.Is(err, errResponded) {
		return
	}
	if errors.Is(err, os.ErrNotExist) {
		fail(w, http.StatusNotFound, "missing-asset")
		return
	}
	if err != nil {
		fault(w, err)
		return
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		fault(w, err)
		return
	}
	if !info.Mode().IsRegular() || info.Size() > maxAsset {
		fault(w, errInvalid)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", "attachment")
	w.Header().Set("ETag", `"`+r.PathValue("hash")+`"`)
	if r.Method == http.MethodGet {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	http.ServeContent(w, r, "", info.ModTime(), f)
}
