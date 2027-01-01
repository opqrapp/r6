package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

func (a *agentTask) saveProposal(ctx context.Context) error {
	s := a.server
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	if _, err := s.checkAgent(ctx, a.source, a.run); err != nil {
		return err
	}
	tx, err := a.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := a.current(ctx, tx); err != nil {
		return err
	}
	p, err := a.plan(ctx, tx)
	if err != nil {
		return err
	}
	if err := p.Save(ctx, tx); err != nil {
		return err
	}
	return tx.Commit()
}

// The only client input is the immutable run ID and the explicit decision.
// Never accept amended operation bytes, file paths or a requester from a client.
func (s *server) decideAgent(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("run")
	if !uuid.MatchString(id) || r.URL.RawQuery != "" || r.ContentLength != 0 {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	var uploaded *agentUpload
	if strings.HasSuffix(r.Pattern, "/apply") {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	for range 2 {
		s.workspaceWrites.RLock()
		err := s.agentDecision(w, r, id, uploaded)
		s.workspaceWrites.RUnlock()
		if err == errResponded {
			return
		}
		if pending, ok := err.(*agentUpload); ok {
			if err = pending.upload(r.Context(), s); err == nil {
				uploaded = pending
				continue
			}
		}
		if err != nil {
			fault(w, err)
			return
		}
		w.WriteHeader(http.StatusNoContent)
		return
	}
	fault(w, errConflict)
}

func (s *server) agentDecision(w http.ResponseWriter, r *http.Request, id string, uploaded *agentUpload) error {
	if s.session(w, r) != current(r) {
		return errResponded
	}
	ws, ok := s.runWorkspace(w, r)
	if !ok {
		return errResponded
	}
	db, err := existingDB(r.Context(), filepath.Join(s.root, ws.SourceID))
	if err != nil {
		return err
	}
	defer db.Close()
	revisions, err := s.runRevisions(r, ws.OrganizationID)
	if err != nil {
		return err
	}
	p, err := comments.Pending(r.Context(), db, current(r), id, revisions)
	if err != nil {
		return err
	}
	if !strings.HasSuffix(r.Pattern, "/apply") {
		return rejectProposal(r.Context(), db, p)
	}
	if uploaded != nil && !uploaded.matches(ws, p) {
		return errConflict
	}
	return s.applyProposal(r.Context(), db, ws, p, uploaded != nil)
}

func rejectProposal(ctx context.Context, db *sql.DB, p comments.Proposal) error {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := p.Consume(ctx, tx, false); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *server) applyProposal(ctx context.Context, db *sql.DB, ws catalog.Workspace, p comments.Proposal, uploaded bool) error {
	var plan agentPlan
	if err := json.Unmarshal(p.Data, &plan, json.RejectUnknownMembers(true)); err != nil {
		return errInvalid
	}
	op, err := parse(plan.Operation, ws.SourceID)
	if err != nil || op.ID != p.ID || *op.Seed {
		return errInvalid
	}
	reply := comments.Post{ID: p.ID, ThreadID: p.Thread, DocumentID: p.Document, IsAgent: true, Body: op.agentReceipt(p.Document)}
	if err := reply.Validate(); err != nil {
		return err
	}
	raw, err := json.Marshal(reply)
	if err != nil {
		return err
	}
	// Reserve before opening a write transaction. A cold quota cache reads
	// this workspace. All three components are bounded by the proposal size.
	size := int64(len(plan.Operation)) + int64(len(raw))
	for _, text := range plan.Files {
		size += int64(len(text))
	}
	release, err := s.reserveBytes(ctx, ws.OrganizationID, size)
	if err != nil {
		return err
	}
	var written int64
	defer func() { release(written) }()
	if s.objects != nil && !uploaded && len(plan.Files) > 0 {
		return &agentUpload{source: ws.SourceID, organization: ws.OrganizationID, proposal: p, assets: op.Assets, files: plan.Files}
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := p.Consume(ctx, tx, true); err != nil {
		return err
	}
	versions, err := json.Marshal(plan.Versions)
	if err != nil {
		return err
	}
	task := agentTask{run: p.Run, fileVersions: versions}
	version, guests, err := task.scope(ctx, tx)
	if err != nil {
		return err
	}
	if version != p.Base || guests != plan.Guests {
		return errConflict
	}
	dir := filepath.Join(s.root, ws.SourceID)
	_, added, err := appendEvent(ctx, tx, dir, op, eventFor(plan.Operation), nil, nil, plan.Files)
	if err != nil {
		return err
	}
	if !added {
		return errConflict
	}
	_, added, err = reply.Append(ctx, tx, string(raw), p.AgentID, p.Name, "", nil, nil)
	if err != nil {
		return err
	}
	if !added {
		return errConflict
	}
	// Install only hashes verified against the operation, after both logs
	// and all projected changes have validated. Count even orphaned uploads.
	for _, item := range op.Assets {
		if text, ok := plan.Files[item.Hash]; ok {
			stored, err := installAgentFile(dir, item.Hash, text)
			written += stored
			if err != nil {
				return err
			}
		}
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	written += int64(len(plan.Operation)) + int64(len(raw))
	s.notifyChange(dir, op)
	s.notify(filepath.Join(dir, "comments"))
	s.notify(filepath.Join(documentWatch(dir, p.Document), "comments"))
	return nil
}

func installAgentFile(dir, digest, text string) (int64, error) {
	if !hash.MatchString(digest) {
		return 0, errInvalid
	}
	path := filepath.Join(dir, "assets", digest)
	temp, size, err := stageAsset(path, strings.NewReader(text))
	if err != nil {
		return 0, err
	}
	defer os.Remove(temp)
	return linkAsset(temp, path, size)
}

// Document-only guests see this reply too. Keep names, file contents, old
// text and the private preview out of their conversation.
func (op operation) agentReceipt(document string) string {
	var changed, removed, created, replaced int
	for _, c := range op.Changes {
		switch {
		case c.ID == document:
			changed, removed = len(c.Rows), len(c.Removed)
		case c.Base == nil:
			created++
		default:
			replaced++
		}
	}
	var parts []string
	if changed != 0 {
		parts = append(parts, fmt.Sprintf("행 %d개 변경", changed))
	}
	if removed != 0 {
		parts = append(parts, fmt.Sprintf("행 %d개 삭제", removed))
	}
	if created != 0 {
		parts = append(parts, fmt.Sprintf("문서·파일 %d개 생성", created))
	}
	if replaced != 0 {
		parts = append(parts, fmt.Sprintf("파일 %d개 교체", replaced))
	}
	return "요청자가 승인한 변경을 적용했습니다. " + strings.Join(parts, ", ")
}
