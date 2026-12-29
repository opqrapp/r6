package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"log"
	"os"
	"path/filepath"
)

type transferFile struct {
	staged, target string
	size           int64
	release        func(int64)
	installed      bool
}

type transferFiles []transferFile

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
	temp, _, err := stageAsset(path, reader)
	if err != nil {
		return err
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
