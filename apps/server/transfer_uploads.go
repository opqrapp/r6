package main

import (
	"context"
	"crypto/sha256"
	"fmt"
	"path/filepath"
	"sync"
	"sync/atomic"
)

const transferUploadWorkers = 4

// Only remember verified immutable PUTs, never a staged file or a grant.
// Each parsed manifest is bounded by maxPayload and has a 64-byte hash per file.
type transferUploadCache [8]struct {
	fingerprint string
	done        []atomic.Bool
}

// Called under workspaceWrites. An overlapping retry may still be uploading
// to a batch, so its individual completion flags are atomic even after eviction.
func (c *transferUploadCache) progress(destination string, files transferFiles) []atomic.Bool {
	h := sha256.New()
	for _, f := range files {
		fmt.Fprintf(h, "%s:%d\n", workspaceKey(destination, filepath.Base(f.target)), f.size)
	}
	id := string(h.Sum(nil))
	for _, batch := range c {
		if batch.fingerprint == id {
			return batch.done
		}
	}
	copy(c[1:], c[:len(c)-1])
	c[0].fingerprint = id
	c[0].done = make([]atomic.Bool, len(files))
	return c[0].done
}

func (s *server) uploadTransfer(ctx context.Context, destination string, files transferFiles, done []atomic.Bool) error {
	ctx, cancel := context.WithCancelCause(ctx)
	defer cancel(nil)
	var workers sync.WaitGroup
	jobs := make(chan int)
	for range min(len(files), transferUploadWorkers) {
		workers.Go(func() {
			for i := range jobs {
				if ctx.Err() != nil {
					return
				}
				f := files[i]
				key := workspaceKey(destination, filepath.Base(f.target))
				if err := s.persistObject(ctx, key, f.staged, f.size); err != nil {
					cancel(err)
					return
				}
				done[i].Store(true)
			}
		})
	}
dispatch:
	for i := range files {
		if done[i].Load() {
			continue
		}
		select {
		case jobs <- i:
		case <-ctx.Done():
			break dispatch
		}
	}
	close(jobs)
	workers.Wait()
	return context.Cause(ctx)
}
