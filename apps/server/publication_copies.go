package main

import (
	"context"
	"errors"
	"os"
)

// An inline archive from before R2 may still be edited or revoked while a
// publication is uploading. Carry only the verified immutable bytes out of
// the transaction, then rebuild the edition from current authorized data.
type publicationCopies struct {
	dir, scope string
	budget     int64
	files      map[string]publicationFile
	release    func(int64)
}

func (*publicationCopies) Error() string { return "pending private publication copies" }

func (t publicationTarget) detachCopies(files map[string]publicationFile, budget int64) error {
	pending := &publicationCopies{dir: t.dir, scope: privateScope(t.workspace, t.author, t.document), budget: budget, files: make(map[string]publicationFile)}
	remaining := budget
	for digest, f := range files {
		if f.PrivateScope != "" {
			continue
		}
		_, path := privateAssetPaths(t.dir, pending.scope, digest)
		local, err := openVerified(path, f.Size)
		if errors.Is(err, os.ErrNotExist) || errors.Is(err, errMissing) {
			if f.Size > remaining {
				return errStorage
			}
			remaining -= f.Size
			pending.files[digest] = f
			continue
		} else if err != nil {
			return err
		}
		if err := local.Close(); err != nil {
			return err
		}
		f.Bytes = nil
		f.PrivateScope = pending.scope
		files[digest] = f
	}
	if len(pending.files) > 0 {
		return pending
	}
	return nil
}

func (p *publicationCopies) upload(ctx context.Context, s *server) error {
	var installed int64
	defer func() { p.release(installed) }()
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	for digest, f := range p.files {
		n, err := s.putPrivateCopy(ctx, p.dir, p.scope, asset{Hash: digest, Size: &f.Size}, f.Bytes, p.budget-installed)
		if err != nil {
			return err
		}
		installed += n
	}
	return nil
}
