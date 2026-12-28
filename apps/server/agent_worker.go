package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"io"
	"log"
	"os"
	"path/filepath"
	"sync"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

// Wakeups are hints. If the channel fills, one bounded directory scan picks
// up all remaining work, just as it does on startup after a restart.
func (s *server) scheduleAgents(source string) {
	select {
	case s.agentWork <- source:
	default:
		select {
		case s.agentScan <- struct{}{}:
		default:
		}
	}
}

func (s *server) startAgents() func() {
	if s.localOnly {
		return func() {}
	}
	ctx, stop := context.WithCancel(context.Background())
	var wg sync.WaitGroup
	worker := time.Now().UTC().Format(time.RFC3339Nano)
	wg.Go(func() {
		for {
			if err := s.scanAgents(ctx); err != nil && ctx.Err() == nil {
				log.Print("cannot resume agent jobs")
			}
			select {
			case <-ctx.Done():
				return
			case <-s.agentScan:
			}
		}
	})
	for range 4 {
		wg.Go(func() {
			for {
				select {
				case <-ctx.Done():
					return
				case source := <-s.agentWork:
					if err := s.handleAgent(ctx, source, worker); err != nil && ctx.Err() == nil {
						log.Print("could not process agent queue")
					}
				}
			}
		})
	}
	return func() { stop(); wg.Wait() }
}

func (s *server) scanAgents(ctx context.Context) error {
	dir, err := os.Open(s.root)
	if err != nil {
		return err
	}
	defer dir.Close()
	for {
		names, err := dir.ReadDir(128)
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
		for _, e := range names {
			if !e.IsDir() || !uuid.MatchString(e.Name()) {
				continue
			}
			select {
			case <-ctx.Done():
				return ctx.Err()
			case s.agentWork <- e.Name():
			}
		}
	}
}

func (s *server) handleAgent(ctx context.Context, source, worker string) error {
	dir := filepath.Join(s.root, source)
	db, err := existingDB(ctx, dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer db.Close()
	r, err := comments.Claim(ctx, db, worker)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	defer s.scheduleAgents(source)
	if err := s.answer(ctx, db, source, r); err != nil {
		stale := errors.Is(err, sql.ErrNoRows) || errors.Is(err, catalog.ErrConflict)
		return r.Fail(ctx, db, stale)
	}
	return nil
}

func (s *server) checkAgent(ctx context.Context, source string, r comments.Run) (string, error) {
	ws, err := s.catalog.Workspace(ctx, r.Requester, source)
	if err != nil {
		return "", err
	}
	if ws.SourceID != source || ws.DocumentID != "" || (!ws.Inherited && ws.Role != "owner") {
		return "", sql.ErrNoRows
	}
	_, _, err = s.catalog.AgentForRun(ctx, r.Requester, ws.OrganizationID, r.AgentID, r.Revision, false)
	return ws.OrganizationID, err
}

func (s *server) answer(ctx context.Context, db *sql.DB, source string, r comments.Run) error {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Minute)
	defer cancel()
	org, err := s.checkAgent(ctx, source, r)
	if err != nil {
		return err
	}
	task := agentTask{db: db, source: source, run: r, server: s}
	input, err := task.input(ctx)
	if err != nil {
		return err
	}
	if !s.limits.accept("agent:"+org, 60) {
		return errors.New("agent request limit")
	}
	// Never hold a SQLite transaction or the sharing lock over a model call.
	text, err := s.completeAgent(ctx, r.Requester, org, r.AgentID, r.Revision, input, &task, false)
	if err != nil {
		return err
	}
	if len(task.edits) > 0 {
		return task.saveProposal(ctx)
	}
	return task.publish(ctx, text)
}

func (a *agentTask) publish(ctx context.Context, text string) error {
	r, s := a.run, a.server
	p := comments.Post{ID: r.ID, ThreadID: r.Thread, DocumentID: r.Document, Body: text, IsAgent: true}
	if err := p.Validate(); err != nil {
		return err
	}
	raw, err := json.Marshal(p)
	if err != nil {
		return err
	}
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	org, err := s.checkAgent(ctx, a.source, r)
	if err != nil {
		return err
	}
	size := int64(len(raw))
	release, err := s.reserveBytes(ctx, org, size)
	if err != nil {
		return err
	}
	var written int64
	defer func() { release(written) }()
	// Keep the read dependencies stable until the reply is recorded.
	tx, err := a.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := a.current(ctx, tx); err != nil {
		return err
	}
	if _, added, err := p.Append(ctx, tx, string(raw), r.AgentID, r.Name, "", nil, nil); err != nil || !added {
		return err
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	written = size
	dir := filepath.Join(s.root, a.source)
	s.notify(filepath.Join(dir, "comments"))
	s.notify(filepath.Join(documentWatch(dir, r.Document), "comments"))
	return nil
}
