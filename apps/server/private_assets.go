package main

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"

	"r6/server/internal/catalog"
	"r6/server/internal/privatetabs"
)

func privateScope(workspace, author, tab string) string {
	return contentHash([]byte(workspace + "\x00" + author + "\x00" + tab))
}

func privateAssetPaths(dir, scope, digest string) (key, path string) {
	return "private/" + filepath.Base(dir) + "/" + scope + "/" + digest, filepath.Join(dir, "private-assets", scope, digest)
}

func (s *server) registerPrivateAssets(prefix string) {
	s.registerPrivateBatch(prefix)
	s.mux.HandleFunc("HEAD "+prefix+"private-tabs", s.measureTraffic(personalSnapshot, s.privateAsset))
	for _, method := range []string{"GET", "PUT"} {
		s.mux.HandleFunc(method+" "+prefix+"private-tabs/{tab}/assets/{hash}", s.measureTraffic(personalFile, s.privateAsset))
	}
}

func (s *server) privateAsset(w http.ResponseWriter, r *http.Request) {
	tab, digest := r.PathValue("tab"), r.PathValue("hash")
	if r.URL.RawQuery != "" || (tab != "" && (!uuid.MatchString(tab) || !hash.MatchString(digest))) {
		fault(w, errInvalid)
		return
	}
	if s.objects == nil {
		fault(w, sql.ErrNoRows)
		return
	}
	if !reserveSlot(w, r, s.privateAssetSlots) {
		return
	}
	defer func() { <-s.privateAssetSlots }()
	if r.Method != http.MethodHead {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	var file *os.File
	err := s.withRepairs(r.Context(), func() error {
		s.workspaceWrites.RLock()
		defer s.workspaceWrites.RUnlock()
		if s.session(w, r) != current(r) {
			return errResponded
		}
		ws, err := s.workspace(r, r.PathValue("workspace"), true)
		if err != nil {
			return err
		}
		if err := s.checkSyncOrigin(r, ws); err != nil {
			return err
		}
		if !ws.Published {
			return errConflict
		}
		if tab != "" {
			file, err = s.accessPrivateFile(w, r, ws, tab, digest)
		}
		return err
	})
	if errors.Is(err, errResponded) {
		return
	}
	if err != nil {
		readFault(w, r, err)
		return
	}
	if tab == "" {
		w.WriteHeader(http.StatusOK)
		return
	}
	if r.Method == http.MethodPut {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil {
		fault(w, err)
		return
	}
	if !info.Mode().IsRegular() || info.Size() > privatetabs.MaxBytes {
		fault(w, errInvalid)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", "attachment")
	w.Header().Set("ETag", `"`+digest+`"`)
	http.ServeContent(w, r, "", info.ModTime(), file)
}

func (s *server) accessPrivateFile(w http.ResponseWriter, r *http.Request, ws catalog.Workspace, tab, digest string) (*os.File, error) {
	ctx := r.Context()
	dir := filepath.Join(s.root, ws.SourceID)
	scope := privateScope(ws.ID, current(r), tab)
	key, path := privateAssetPaths(dir, scope, digest)
	if r.Method == http.MethodPut {
		size := r.ContentLength
		if size > privatetabs.MaxBytes {
			return nil, errTooLarge
		}
		if size < 0 {
			size = privatetabs.MaxBytes
		}
		return nil, s.storePrivateFile(w, r, ws, key, path, size, http.MaxBytesReader(w, r.Body, size))
	}
	// A probe can deduplicate a staged upload. Reading any bytes requires
	// a current reference, even if an older edition still pins the file.
	if r.Method == http.MethodHead {
		file, err := openVerified(path, -1)
		if !errors.Is(err, os.ErrNotExist) && !errors.Is(err, errMissing) {
			return file, err
		}
	}
	db, err := existingDB(ctx, dir)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	owner := privatetabs.Scope{Workspace: ws.ID, Author: current(r)}
	snapshot, err := owner.Read(ctx, db, tab)
	if errors.Is(err, privatetabs.ErrGone) {
		return nil, sql.ErrNoRows
	}
	if err != nil {
		return nil, err
	}
	files, err := privateFiles(snapshot.Data)
	if err != nil {
		return nil, err
	}
	for _, f := range files {
		if f.Asset.Hash == digest && f.external(snapshot.Data) {
			return s.openCommitted(key, path, *f.Asset.Size)
		}
	}
	return nil, sql.ErrNoRows
}

// Only local files that have already reached the object store are visible to
// HEAD and subsequent snapshot writes. Concurrent uploads charge one link.
func (s *server) storePrivateFile(w http.ResponseWriter, r *http.Request, ws catalog.Workspace, key, path string, limit int64, body io.Reader) error {
	ctx := r.Context()
	release, err := s.reserveBytes(ctx, ws.OrganizationID, limit)
	if err != nil {
		return err
	}
	var committed int64
	defer func() { release(committed) }()
	// Slow clients and R2 must not block revocation. Revalidate both the
	// session and the projection before publishing any local file.
	s.workspaceWrites.RUnlock()
	tmp, size, err := stageAsset(path, body)
	if err == nil {
		defer os.Remove(tmp)
		err = s.persistObject(ctx, key, tmp, size)
	}
	s.workspaceWrites.RLock()
	if err != nil {
		return err
	}
	if s.session(w, r) != current(r) {
		return errResponded
	}
	now, err := s.workspace(r, ws.ID, true)
	if err != nil {
		return err
	}
	if !now.Published || now.SourceID != ws.SourceID || now.OrganizationID != ws.OrganizationID {
		return errConflict
	}
	committed, err = linkAsset(tmp, path, size)
	return err
}

// The caller has resolved this exact asset from a committed tab or edition.
func (s *server) privateFilePath(_ context.Context, dir, scope string, a asset) (string, error) {
	if !hash.MatchString(scope) || !hash.MatchString(a.Hash) || a.Size == nil || *a.Size < 0 || *a.Size > privatetabs.MaxBytes {
		return "", errInvalid
	}
	key, path := privateAssetPaths(dir, scope, a.Hash)
	f, err := s.openCommitted(key, path, *a.Size)
	if err != nil {
		return "", err
	}
	return path, f.Close()
}

// Migration and publication can encounter an inline copy predating R2.
// The caller accounts for installed links even when the database write fails.
func (s *server) putPrivateCopy(ctx context.Context, dir, scope string, a asset, body []byte, budget int64) (int64, error) {
	key, path := privateAssetPaths(dir, scope, a.Hash)
	if f, err := openVerified(path, *a.Size); err == nil {
		return 0, f.Close()
	} else if !errors.Is(err, os.ErrNotExist) && !errors.Is(err, errMissing) {
		return 0, err
	}
	if int64(len(body)) > budget {
		return 0, errStorage
	}
	tmp, size, err := stageAsset(path, bytes.NewReader(body))
	if err != nil {
		return 0, err
	}
	defer os.Remove(tmp)
	if err = s.persistObject(ctx, key, tmp, size); err != nil {
		return 0, err
	}
	return linkAsset(tmp, path, size)
}

// A compact write can refer to an earlier version's local file, but a hash
// alone is not enough to recover a remote orphan after an aborted upload.
func (s *server) requireTabFile(r *http.Request, ws catalog.Workspace, scope string, a asset) error {
	ctx := r.Context()
	dir := filepath.Join(s.root, ws.SourceID)
	db, err := existingDB(ctx, dir)
	if err != nil {
		return err
	}
	defer db.Close()
	owner := privatetabs.Scope{Workspace: ws.ID, Author: current(r)}
	snapshot, err := owner.Read(ctx, db, r.PathValue("tab"))
	if errors.Is(err, privatetabs.ErrGone) || errors.Is(err, sql.ErrNoRows) {
		return errMissing
	}
	if err != nil {
		return err
	}
	files, err := privateFiles(snapshot.Data)
	if err != nil {
		return err
	}
	for _, file := range files {
		if file.external(snapshot.Data) && file.Asset.Hash == a.Hash && *file.Asset.Size == *a.Size {
			_, err = s.privateFilePath(ctx, dir, scope, a)
			return err
		}
	}
	return errMissing
}
