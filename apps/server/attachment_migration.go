package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"io/fs"
	"net/url"
	"os"
	"path/filepath"
	"syscall"
)

func writeTrafficSummary(report trafficReport) {
	if err := json.MarshalWrite(os.Stdout, report); err != nil {
		return
	}
	os.Stdout.WriteString("\n")
}

func (s *server) lockWriter() (*os.File, error) {
	lock, err := os.OpenFile(filepath.Join(filepath.Dir(s.root), ".writer.lock"), os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return nil, err
	}
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		lock.Close()
		return nil, errors.New("server data directory is in use")
	}
	return lock, nil
}

// The service uses the same exclusive writer lock. Never convert a live tree.
// A failed run may have installed immutable files. Every snapshot is independently
// restartable and retains its inline bytes until all its objects are durable.
func (s *server) syncAttachments(ctx context.Context) error {
	if s.objects == nil {
		return errors.New("configure R6_ASSET_R2 before syncing attachments")
	}
	lock, err := s.lockWriter()
	if err != nil {
		return err
	}
	defer lock.Close()
	source := url.URL{Scheme: "file", Path: filepath.Join(s.root, "catalog.sqlite"), RawQuery: "mode=ro"}
	db, err := sql.Open("sqlite", source.String())
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.QueryContext(ctx, "SELECT id FROM workspaces WHERE id NOT IN (SELECT id FROM purged_workspaces)")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var space string
		if err = rows.Scan(&space); err != nil {
			return err
		}
		if !uuid.MatchString(space) {
			return errInvalid
		}
		if err = s.syncSpaceAttachments(ctx, filepath.Join(s.root, space)); err != nil {
			return err
		}
	}
	return rows.Err()
}

func (s *server) syncSpaceAttachments(ctx context.Context, dir string) error {
	info, err := os.Lstat(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if !info.IsDir() {
		return errInvalid
	}
	for _, name := range []string{"assets", "private-assets"} {
		root := filepath.Join(dir, name)
		if _, err := os.Lstat(root); errors.Is(err, os.ErrNotExist) {
			continue
		}
		err := filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if entry.IsDir() {
				if path == root || name == "private-assets" && filepath.Dir(path) == root && hash.MatchString(entry.Name()) {
					return nil
				}
				return errInvalid
			}
			if entry.Type()&os.ModeSymlink != 0 {
				return errInvalid
			}
			if !hash.MatchString(entry.Name()) {
				return nil
			}
			info, err := entry.Info()
			if err != nil {
				return err
			}
			key := workspaceKey(filepath.Base(dir), entry.Name())
			if name == "private-assets" {
				if filepath.Dir(path) == root {
					return errInvalid
				}
				key, _ = privateAssetPaths(dir, filepath.Base(filepath.Dir(path)), entry.Name())
			}
			return s.persistObject(ctx, key, path, info.Size())
		})
		if err != nil {
			return err
		}
	}
	path := filepath.Join(dir, "workspace.sqlite")
	info, err = os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errInvalid
	}
	db, err := existingDB(ctx, dir)
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.QueryContext(ctx, "SELECT hash,size FROM assets")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var digest string
		var size int64
		if err = rows.Scan(&digest, &size); err != nil {
			return err
		}
		if !hash.MatchString(digest) || checkAssetFile(filepath.Join(dir, "assets", digest), size) != nil {
			return errMissing
		}
	}
	if err = rows.Err(); err != nil {
		return err
	}
	if err = s.convertSnapshots(ctx, db, dir, tabSnapshots); err != nil {
		return err
	}
	return s.convertSnapshots(ctx, db, dir, webSnapshots)
}

type snapshotKind string

const (
	tabSnapshots snapshotKind = "private_tabs"
	webSnapshots snapshotKind = "web_publications"
)

func (s *server) convertSnapshots(ctx context.Context, db *sql.DB, dir string, kind snapshotKind) error {
	var present bool
	err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?)", string(kind)).Scan(&present)
	if err != nil || !present {
		return err
	}
	var query, update string
	switch kind {
	case tabSnapshots:
		query = "SELECT rowid,workspace,author,id,data FROM private_tabs WHERE rowid>? AND data IS NOT NULL ORDER BY rowid LIMIT 1"
		update = "UPDATE private_tabs SET data=? WHERE rowid=? AND data=?"
	case webSnapshots:
		query = "SELECT rowid,'',author,document,snapshot FROM web_publications WHERE rowid>? AND author<>'' ORDER BY rowid LIMIT 1"
		update = "UPDATE web_publications SET snapshot=? WHERE rowid=? AND snapshot=?"
	default:
		return errInvalid
	}
	var id int64
	for {
		var workspace, author, tab string
		var raw, converted []byte
		err = db.QueryRowContext(ctx, query, id).Scan(&id, &workspace, &author, &tab, &raw)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		if kind == webSnapshots {
			workspace = filepath.Base(dir)
		}
		scope := privateScope(workspace, author, tab)
		put := func(a asset, body []byte) error {
			_, err := s.putPrivateCopy(ctx, dir, scope, a, body, maxPayload)
			return err
		}
		if kind == webSnapshots {
			converted, err = splitPrivateEdition(dir, scope, raw, put)
		} else {
			converted, err = splitPrivateArchive(raw, put)
			if err == nil && bytes.Contains(raw, []byte(privateMarker)) {
				// Already separated tabs can exceed the legacy inline response limit.
				files, parseErr := privateFiles(converted)
				if parseErr != nil {
					return parseErr
				}
				for _, f := range files {
					if _, err = s.privateFilePath(ctx, dir, scope, f.Asset); err != nil {
						return err
					}
				}
			} else if err == nil {
				var original []byte
				original, err = s.expandPrivateArchive(ctx, dir, scope, converted, false)
				if err == nil && !bytes.Equal(original, raw) {
					return errConflict
				}
			}
		}
		if err != nil {
			return err
		}
		if !bytes.Equal(raw, converted) {
			if err = requireChange(db.ExecContext(ctx, update, converted, id, raw)); err != nil {
				return err
			}
		}
	}
}

func splitPrivateEdition(dir, scope string, raw []byte, put func(asset, []byte) error) ([]byte, error) {
	var snapshot publicationSnapshot
	if err := json.Unmarshal(raw, &snapshot, json.RejectUnknownMembers(true)); err != nil {
		return nil, err
	}
	changed := false
	for digest, f := range snapshot.Files {
		if !hash.MatchString(digest) || f.Size < 0 || f.Size > maxPayload {
			return nil, errInvalid
		}
		a := asset{Hash: digest, Size: &f.Size}
		if f.PrivateScope != "" {
			if f.PrivateScope != scope {
				return nil, errInvalid
			}
			_, path := privateAssetPaths(dir, scope, digest)
			if err := verifyTransferAsset(path, a); err != nil {
				return nil, err
			}
			continue
		}
		if int64(len(f.Bytes)) != f.Size || contentHash(f.Bytes) != digest {
			return nil, errInvalid
		}
		if err := put(a, f.Bytes); err != nil {
			return nil, err
		}
		f.Bytes = nil
		f.PrivateScope = scope
		snapshot.Files[digest] = f
		changed = true
	}
	if !changed {
		return raw, nil
	}
	return json.Marshal(snapshot)
}
