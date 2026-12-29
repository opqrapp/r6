package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	guuid "github.com/google/uuid"
)

// The opaque plan token binds both rosters, locations and the reviewed versions.
// The source administrator never receives a destination folder ID or guest list.
const approvalSchema = `CREATE TABLE IF NOT EXISTS transfer_approvals (
 id TEXT PRIMARY KEY, requester TEXT NOT NULL, token TEXT NOT NULL,
 summary TEXT NOT NULL, expires INTEGER NOT NULL, approved INTEGER NOT NULL DEFAULT 0,
 UNIQUE(requester,token)
) STRICT`

type transferApproval struct {
	ID          string   `json:"id"`
	Requester   string   `json:"requester"`
	Destination string   `json:"destination"`
	Names       []string `json:"names"`
	Move        bool     `json:"move"`
	Approved    bool     `json:"approved"`
}

func (s *server) approveTransfer(ctx context.Context, p *transferPlan) error {
	if len(p.Request.Private) != 0 || p.Source.Role != "editor" || !p.Source.Inherited || p.Result.Token == "" {
		return errReadOnly
	}
	db := p.SourceDB
	if _, err := db.ExecContext(ctx, approvalSchema); err != nil {
		return err
	}
	now := time.Now().Unix()
	if _, err := db.ExecContext(ctx, "DELETE FROM transfer_approvals WHERE expires<=?", now); err != nil {
		return err
	}
	var approved bool
	err := db.QueryRowContext(ctx, "SELECT id,approved FROM transfer_approvals WHERE requester=? AND token=?", p.User, p.Result.Token).Scan(&p.Result.ApprovalID, &approved)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		p.Result.Approval = "required"
	case err != nil:
		return err
	case approved:
		p.Result.Approval = "approved"
	default:
		p.Result.Approval = "pending"
	}
	if p.Request.Preview {
		return nil
	}
	if p.Request.Token != p.Result.Token {
		return errConflict
	}
	if p.Request.Approval == "request" {
		if p.Result.Approval != "required" {
			return nil
		}
		profile, err := s.catalog.Profile(ctx, p.User)
		if err != nil {
			return err
		}
		req := transferApproval{ID: strings.ToUpper(guuid.NewString()), Requester: profile.Email, Move: p.Request.Move}
		for _, org := range profile.Organizations {
			if org.ID != p.Destination.OrganizationID || org.Role == "guest" || len(org.ID) < 8 {
				continue
			}
			req.Destination = org.Name + " · " + org.ID[:8] + " (팀 전체)"
			if org.ID == profile.PersonalOrganizationID {
				req.Destination = "요청자의 개인 공간"
			}
		}
		if req.Destination == "" {
			return errReadOnly
		}
		for _, id := range p.selected {
			entry, ok := p.Entries[id]
			if !ok {
				return errConflict
			}
			req.Names = append(req.Names, entry.Name)
		}
		data, err := json.Marshal(req)
		if err != nil || len(data) > 12<<10 {
			return errTooLarge
		}
		// Keep the complete listing below AccountHTTP's response limit.
		if err := requireChange(db.ExecContext(ctx, `INSERT INTO transfer_approvals(id,requester,token,summary,expires)
    SELECT ?,?,?,?,? WHERE (SELECT count(*) FROM transfer_approvals)<96`,
			req.ID, p.User, p.Result.Token, string(data), time.Now().Add(24*time.Hour).Unix())); err != nil {
			return err
		}
		p.Result.Approval = "pending"
		p.Result.ApprovalID = req.ID
		return nil
	}
	if !approved || p.Request.Approval != "" {
		return errReadOnly
	}
	// Consume before publishing. A failed write may need a new approval, never
	// permission to send another copy under a different operation ID.
	return requireChange(db.ExecContext(ctx, "DELETE FROM transfer_approvals WHERE requester=? AND token=? AND approved=1 AND expires>?", p.User, p.Result.Token, now))
}

func (s *server) transferApprovals(w http.ResponseWriter, r *http.Request) {
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	var decision struct {
		ID     string `json:"id"`
		Action string `json:"action"`
	}
	if r.Method == "POST" {
		if !readRequest(w, r, &decision) {
			return
		}
		if !uuid.MatchString(decision.ID) {
			fault(w, errInvalid)
			return
		}
	}
	s.workspaceWrites.Lock()
	defer s.workspaceWrites.Unlock()
	if s.session(w, r) != current(r) {
		return
	}
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if ws.DocumentID != "" || !ws.Published || (!ws.CanManage && !ws.Inherited) {
		fault(w, errReadOnly)
		return
	}
	ctx := r.Context()
	db, err := existingDB(ctx, filepath.Join(s.root, ws.ID))
	if err != nil {
		readFault(w, r, err)
		return
	}
	defer db.Close()
	list, err := reviewTransfers(ctx, db, current(r), ws.CanManage, decision.ID, decision.Action)
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, 200, list)
}

func reviewTransfers(ctx context.Context, db *sql.DB, user string, admin bool, id, action string) ([]transferApproval, error) {
	if _, err := db.ExecContext(ctx, approvalSchema); err != nil {
		return nil, err
	}
	now := time.Now().Unix()
	if id != "" {
		var err error
		switch {
		case admin && action == "approve":
			err = requireChange(db.ExecContext(ctx, "UPDATE transfer_approvals SET approved=1 WHERE id=? AND approved=0 AND expires>?", id, now))
		case admin && action == "reject":
			err = requireChange(db.ExecContext(ctx, "DELETE FROM transfer_approvals WHERE id=?", id))
		case !admin && action == "cancel":
			err = requireChange(db.ExecContext(ctx, "DELETE FROM transfer_approvals WHERE id=? AND requester=?", id, user))
		default:
			return nil, errReadOnly
		}
		if err != nil {
			return nil, err
		}
	}
	rows, err := db.QueryContext(ctx, `SELECT summary,approved FROM transfer_approvals
  WHERE expires>? AND (? OR requester=?) ORDER BY expires,id LIMIT 96`, now, admin, user)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	list := []transferApproval{}
	for rows.Next() {
		var data string
		var approved bool
		if err := rows.Scan(&data, &approved); err != nil {
			return nil, err
		}
		var item transferApproval
		if err := json.Unmarshal([]byte(data), &item); err != nil {
			return nil, err
		}
		item.Approved = approved
		list = append(list, item)
	}
	return list, rows.Err()
}
