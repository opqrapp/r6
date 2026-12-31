package catalog

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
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
	Inherited         bool   `json:"inherited,omitzero"`
	Role              string `json:"role"`
	DocumentID        string `json:"documentID,omitempty"`
	DocumentKey       string `json:"documentKey,omitempty"`
	RegisteredBy      string `json:"-"`
	SourceID          string `json:"-"`
	RegistrationOrder int64  `json:"-"`
	Email             string `json:"-"`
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
	if err := tx.QueryRowContext(ctx, "SELECT 1 FROM memberships WHERE user_id=? AND organization_id=? AND role='admin'", user, r.OrganizationID).Scan(&count); err != nil {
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
	if err = tx.QueryRowContext(ctx, "SELECT count(*) FROM workspaces WHERE organization_id=? AND id NOT IN (SELECT id FROM purged_workspaces)", r.OrganizationID).Scan(&count); err != nil {
		return "", err
	}
	if count >= MaxSpaces {
		return "", ErrLimit
	}
	id, err = insertWorkspace(ctx, tx, user, r)
	if err != nil {
		return "", err
	}
	// Only the internal personal registration uses this non-UUID request ID.
	// Replays returned above must never add a company to an existing account.
	if r.RequestID == defaultRequest {
		if err := registerStarterCompany(ctx, tx, user, id); err != nil {
			return "", err
		}
	}
	return id, tx.Commit()
}

func insertWorkspace(ctx context.Context, tx *sql.Tx, user string, r Registration) (string, error) {
	id, err := newID()
	if err != nil {
		return "", err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO workspaces(id,organization_id,name,registered_by,request_id) VALUES(?,?,?,?,?)`, id, r.OrganizationID, r.Name, user, r.RequestID)
	return id, err
}

const membershipAccess = `CASE m.role WHEN 'admin' THEN 'owner' WHEN 'member' THEN 'editor' END`

// A guest only sees grants addressed to their stable account ID. Membership
// wins over an old grant, including after an administrator is added offline.
const accessible = `WITH access(id,source,document,role,inherited) AS (
    SELECT w.id,w.id,'',` + membershipAccess + `,m.role='member' FROM memberships m
        JOIN workspaces w ON w.organization_id=m.organization_id WHERE m.user_id=?1
    UNION ALL
    SELECT CASE WHEN g.document='' THEN g.workspace_id ELSE g.id END,g.workspace_id,g.document,g.role,0
        FROM grants g JOIN workspaces w ON w.id=g.workspace_id
        WHERE g.user_id=?1 AND NOT EXISTS(SELECT 1 FROM memberships m
            WHERE m.organization_id=w.organization_id AND m.user_id=?1)
) SELECT a.id,w.id,a.document,w.organization_id,
     CASE WHEN a.document='' THEN coalesce(d.display_name,w.name) ELSE '' END,
     w.registered_by,coalesce(d.revision,0),coalesce(d.deleted,0),a.role,a.inherited,` + publicEmail + `,
     a.role='owner' AND EXISTS(SELECT 1 FROM legacy_bindings b WHERE b.workspace_id=w.id AND b.user_id=?1),w.rowid
     FROM access a JOIN workspaces w ON w.id=a.source JOIN users u ON u.id=?1
     LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
     WHERE (a.role='owner' OR coalesce(d.deleted,0)=0)
       AND NOT EXISTS(SELECT 1 FROM purged_workspaces p WHERE p.id=w.id)`

func scanWorkspace(row interface{ Scan(...any) error }) (Workspace, error) {
	var ws Workspace
	err := row.Scan(&ws.ID, &ws.SourceID, &ws.DocumentID, &ws.OrganizationID, &ws.Name, &ws.RegisteredBy,
		&ws.Revision, &ws.Deleted, &ws.Role, &ws.Inherited, &ws.Email, &ws.CanMigrateLocalV2, &ws.RegistrationOrder)
	ws.CanManage = ws.Role == "owner"
	if ws.DocumentID != "" {
		// This is a lookup key, never a grant. The same document has a
		// different public workspace ID for every document-only recipient.
		key := sha256.Sum256([]byte("r6-doc-v1/" + ws.SourceID + "/" + ws.DocumentID))
		ws.DocumentKey = hex.EncodeToString(key[:])
	}
	return ws, err
}

func (s *Store) Workspace(ctx context.Context, user, id string) (Workspace, error) {
	return scanWorkspace(s.db.QueryRowContext(ctx, accessible+" AND a.id=? AND coalesce(d.deleted,0)=0", user, id))
}

const PageSize = 32

type WorkspaceCursor struct {
	RegistrationOrder int64
	Alias             string
	LegacyOffset      int64
}

func (s *Store) Candidates(ctx context.Context, user, org string, after WorkspaceCursor) ([]Workspace, error) {
	if org != "" {
		var member int
		if err := s.db.QueryRowContext(ctx, `SELECT 1 FROM memberships WHERE user_id=?1 AND organization_id=?2
            UNION ALL SELECT 1 FROM grants g JOIN workspaces w ON w.id=g.workspace_id
            LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
            WHERE g.user_id=?1 AND w.organization_id=?2 AND coalesce(d.deleted,0)=0 LIMIT 1`, user, org).Scan(&member); err != nil {
			return nil, err
		}
	}
	// Earlier memberships or grants may disappear between pages. Only document
	// grants share a registration order and need a second key.
	rows, err := s.db.QueryContext(ctx, accessible+`
        AND (?2='' OR w.organization_id=?2)
        AND (w.rowid>?3 OR (w.rowid=?3 AND ?4<>'' AND a.document<>'' AND a.id>?4))
        ORDER BY w.rowid,a.id LIMIT ?5 OFFSET ?6`,
		user, org, after.RegistrationOrder, after.Alias, PageSize+1, after.LegacyOffset)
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

// Each registered workspace maps to the JSON array of its document aliases.
// Include trashed workspaces so their grants survive restoration.
func (s *Store) WorkspaceProjections(ctx context.Context, org string) (map[string]string, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT w.id,(SELECT json_group_array(g.id) FROM grants g
        WHERE g.workspace_id=w.id AND g.document<>'')
        FROM workspaces w WHERE w.organization_id=? AND w.id NOT IN (SELECT id FROM purged_workspaces) LIMIT ?`, org, MaxSpaces+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	ids := make(map[string]string)
	for rows.Next() {
		var id, aliases string
		if err := rows.Scan(&id, &aliases); err != nil {
			return nil, err
		}
		if len(ids) >= MaxSpaces {
			return nil, ErrLimit
		}
		ids[id] = aliases
	}
	return ids, rows.Err()
}
