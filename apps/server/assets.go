package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
)

func (s *server) assetPath(w http.ResponseWriter, r *http.Request) string {
	dir := s.directory(w, r)
	if dir == "" {
		return ""
	}
	id := r.PathValue("hash")
	if !hash.MatchString(id) {
		fault(w, errInvalid)
		return ""
	}
	return filepath.Join(dir, "assets", id)
}

func (s *server) upload(w http.ResponseWriter, r *http.Request) {
	path := s.assetPath(w, r)
	if path == "" {
		return
	}
	if r.ContentLength > maxAsset {
		fail(w, http.StatusRequestEntityTooLarge, "too-large")
		return
	}
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	body := http.MaxBytesReader(w, r.Body, maxAsset)
	if err := storeAsset(path, body); err != nil {
		fault(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// Only a completely written, verified file becomes visible at its hash.
func storeAsset(path string, src io.Reader) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(dir, ".upload-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	h := sha256.New()
	_, err = io.Copy(io.MultiWriter(f, h), src)
	if err == nil && hex.EncodeToString(h.Sum(nil)) != filepath.Base(path) {
		err = errInvalid
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil || closeErr != nil {
		return errors.Join(err, closeErr)
	}
	return os.Rename(f.Name(), path)
}

func (s *server) download(w http.ResponseWriter, r *http.Request) {
	path := s.assetPath(w, r)
	if path == "" {
		return
	}
	f, err := os.Open(path)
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
