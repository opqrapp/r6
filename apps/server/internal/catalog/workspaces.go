package catalog

import (
	"context"
	"database/sql"
	"errors"
)

const MaxSpaces = 256

var (
	ErrLimit    = errors.New("workspace-limit")
	ErrConflict = errors.New("request-conflict")
)

type Workspace struct {
	ID                string `json:"id"`
	OrganizationID    string `json:"organizationID"`
	Name              string `json:"name"`
	Published         bool   `json:"published"`
	CanMigrateLocalV2 bool   `json:"canMigrateLocalV2"`
	Revision          int64  `json:"revision"`
	Deleted           bool   `json:"deleted"`
	IsDefault         bool   `json:"isDefault"`
	CanManage         bool   `json:"canManage"`
	RegisteredBy      string `json:"-"`
}

type Registration struct {
	OrganizationID string `json:"organizationID"`
	Name           string `json:"name"`
	RequestID      string `json:"requestID"`
}

func (s *Store) Register(ctx context.Context, user string, r Registration) (string, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	var count int
	if err := tx.QueryRowContext(ctx, "SELECT 1 FROM memberships WHERE user_id=? AND organization_id=?", user, r.OrganizationID).Scan(&count); err != nil {
		return "", err
	}
	var id, org, name string
	err = tx.QueryRowContext(ctx, "SELECT id,organization_id,name FROM workspaces WHERE registered_by=? AND request_id=?", user, r.RequestID).Scan(&id, &org, &name)
	if err == nil {
		if org != r.OrganizationID || name != r.Name {
			return "", ErrConflict
		}
		return id, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return "", err
	}
	if err = tx.QueryRowContext(ctx, "SELECT count(*) FROM workspaces WHERE organization_id=?", r.OrganizationID).Scan(&count); err != nil {
		return "", err
	}
	if count >= MaxSpaces {
		return "", ErrLimit
	}
	id, err = newID()
	if err != nil {
		return "", err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO workspaces(id,organization_id,name,registered_by,request_id) VALUES(?,?,?,?,?)`, id, r.OrganizationID, r.Name, user, r.RequestID)
	if err != nil {
		return "", err
	}
	return id, tx.Commit()
}

const accessible = `SELECT w.id,w.organization_id,coalesce(d.display_name,w.name),w.registered_by,
     coalesce(d.revision,0),coalesce(d.deleted,0),m.role='admin',
     EXISTS(SELECT 1 FROM legacy_bindings b WHERE b.workspace_id=w.id AND b.user_id=m.user_id)
     FROM memberships m JOIN workspaces w ON w.organization_id=m.organization_id
     LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
     WHERE m.user_id=?`

func scanWorkspace(row interface{ Scan(...any) error }) (Workspace, error) {
	var ws Workspace
	err := row.Scan(&ws.ID, &ws.OrganizationID, &ws.Name, &ws.RegisteredBy,
		&ws.Revision, &ws.Deleted, &ws.CanManage, &ws.CanMigrateLocalV2)
	return ws, err
}

func (s *Store) Workspace(ctx context.Context, user, id string) (Workspace, error) {
	return scanWorkspace(s.db.QueryRowContext(ctx, accessible+" AND w.id=? AND coalesce(d.deleted,0)=0", user, id))
}

const PageSize = 32

func (s *Store) Candidates(ctx context.Context, user, org string, after int64) ([]Workspace, error) {
	if org != "" {
		var member int
		if err := s.db.QueryRowContext(ctx, "SELECT 1 FROM memberships WHERE user_id=? AND organization_id=?", user, org).Scan(&member); err != nil {
			return nil, err
		}
	}
	rows, err := s.db.QueryContext(ctx, accessible+" AND (?='' OR w.organization_id=?) ORDER BY w.rowid LIMIT ? OFFSET ?", user, org, org, PageSize+1, after)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var result []Workspace
	for rows.Next() {
		ws, err := scanWorkspace(rows)
		if err != nil {
			return nil, err
		}
		result = append(result, ws)
	}
	return result, rows.Err()
}

func (s *Store) WorkspaceIDs(ctx context.Context, org string) ([]string, error) {
	return workspaceIDs(ctx, s.db, org)
}

func workspaceIDs(ctx context.Context, db queryer, org string) ([]string, error) {
	rows, err := db.QueryContext(ctx, "SELECT id FROM workspaces WHERE organization_id=? LIMIT ?", org, MaxSpaces+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		if len(ids) >= MaxSpaces {
			return nil, ErrLimit
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}
