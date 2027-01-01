package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"time"
)

type transferFile struct {
	staged, target string
	size           int64
	release        func(int64)
	installed      bool
}

type transferFiles []transferFile

// Repair committed sources before consuming a one-time approval. A repair
// restarts the request from the permission and snapshot checks.
func (s *server) requireTransferSources(p *transferPlan) error {
	dir := filepath.Join(s.root, p.Source.ID)
	for _, item := range p.incoming.Assets {
		if _, private := p.PrivateAssets[item.Hash]; private {
			continue
		}
		if err := s.requireLocal(dir, item.Hash, *item.Size); err != nil {
			return err
		}
	}
	return nil
}

// Stage verified bytes outside the download route. An aborted plan must not
// leave a readable object or remove an earlier upload at the destination.
func (s *server) stageTransfer(ctx context.Context, p *transferPlan, stage string) (files transferFiles, err error) {
	defer func() {
		if err != nil {
			files.finish(false)
		}
	}()
	if err := os.MkdirAll(filepath.Join(stage, "assets"), 0700); err != nil {
		return files, err
	}
	for _, item := range p.incoming.Assets {
		if err := ctx.Err(); err != nil {
			return files, err
		}
		f := transferFile{
			staged: filepath.Join(stage, "assets", item.Hash),
			target: filepath.Join(s.root, p.Destination.ID, "assets", item.Hash),
			size:   *item.Size,
		}
		err := checkAssetFile(f.target, f.size)
		if err == nil {
			if err := verifyTransferAsset(f.target, item); err != nil {
				return files, err
			}
			if err := os.Link(f.target, f.staged); err != nil {
				return files, err
			}
			continue
		}
		if !errors.Is(err, errMissing) {
			return files, err
		}
		f.release, err = s.reserveBytes(ctx, p.Destination.OrganizationID, f.size)
		if err != nil {
			return files, err
		}
		files = append(files, f)
		if err := p.stageFile(s.root, f.staged, item); err != nil {
			_, private := p.PrivateAssets[item.Hash]
			if !private && s.objects != nil && (errors.Is(err, errMissing) || errors.Is(err, errInvalid) || errors.Is(err, os.ErrNotExist)) {
				if repair := s.requireLocal(filepath.Join(s.root, p.Source.ID), item.Hash, f.size); repair != nil {
					return files, repair
				}
			}
			return files, err
		}
	}
	return files, nil
}

// A move must not retire its intact source in favour of an unreadable
// destination file, even if its name and size match the manifest.
func verifyTransferAsset(path string, item asset) error {
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	h := sha256.New()
	n, err := io.Copy(h, io.LimitReader(file, maxAsset+1))
	if err != nil {
		return err
	}
	if n != *item.Size || hex.EncodeToString(h.Sum(nil)) != item.Hash {
		return errMissing
	}
	return nil
}

func (p *transferPlan) stageFile(root, path string, item asset) error {
	var reader io.Reader
	if data, ok := p.PrivateAssets[item.Hash]; ok {
		reader = bytes.NewReader(data)
	} else {
		source := filepath.Join(root, p.Source.ID, "assets", item.Hash)
		if err := checkAssetFile(source, *item.Size); err != nil {
			return err
		}
		file, err := os.Open(source)
		if err != nil {
			return err
		}
		defer file.Close()
		reader = file
	}
	temp, size, err := stageAsset(path, reader)
	if err != nil {
		return err
	}
	if size != *item.Size {
		return errMissing
	}
	return os.Rename(temp, path)
}

func (files transferFiles) install() error {
	for i := range files {
		f := &files[i]
		if err := os.MkdirAll(filepath.Dir(f.target), 0700); err != nil {
			return err
		}
		if err := os.Link(f.staged, f.target); err != nil {
			return err
		}
		f.installed = true
	}
	return nil
}

func (files transferFiles) finish(committed bool) {
	for _, f := range files {
		if f.installed && !committed {
			if err := os.Remove(f.target); err != nil {
				log.Printf("cleaning transferred asset: %v", err)
			} else {
				f.installed = false
			}
		}
		if f.installed {
			f.release(f.size)
		} else {
			f.release(0)
		}
	}
}

// Release the exclusive workspace gate during network I/O. Only private
// staging files exist at this point. Repeat the preview and permission checks
// before a destination can see the objects or a move can retire its source.
func (s *server) persistTransfer(r *http.Request, p *transferPlan, files transferFiles) error {
	ctx := r.Context()
	done := s.transferUploads.progress(p.Destination.ID, files)
	s.workspaceWrites.Unlock()
	uploadErr := s.uploadTransfer(ctx, p.Destination.ID, files, done)
	s.workspaceWrites.Lock()
	if uploadErr != nil {
		return uploadErr
	}
	user, err := s.catalog.Authenticate(ctx, bearer(r), time.Now())
	if err != nil {
		return err
	}
	if user != p.User {
		return errReadOnly
	}
	fresh := &transferPlan{User: user, Request: p.Request, SourceDB: p.SourceDB, DestinationDB: p.DestinationDB,
		Result: transferResult{Names: map[string]string{}, IDs: map[string]string{}}}
	if err := s.transferAccess(r, fresh); err != nil {
		return err
	}
	if err := s.checkTransfer(ctx, fresh); err != nil {
		return err
	}
	if fresh.Result.Token != p.Result.Token || fresh.needsApproval != p.needsApproval {
		return errConflict
	}
	return nil
}
