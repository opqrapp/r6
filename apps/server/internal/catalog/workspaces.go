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
	ErrLimit                = errors.New("workspace-limit")
	ErrConflict             = errors.New("request-conflict")
	ErrRegistrationRejected = errors.New("registration-rejected")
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
	ExplicitAccess    bool   `json:"explicitAccess,omitzero"`
	Inherited         bool   `json:"inherited,omitzero"`
	Role              string `json:"role"`
	DocumentID        string `json:"documentID,omitempty"`
	DocumentKey       string `json:"documentKey,omitempty"`
	PendingAccess     bool   `json:"-"`
	RegisteredBy      string `json:"-"`
	SourceID          string `json:"-"`
	RegistrationOrder int64  `json:"-"`
	Email             string `json:"-"`
}

type Registration struct {
	OrganizationID string        `json:"organizationID"`
	Name           string        `json:"name"`
	RequestID      string        `json:"requestID"`
	Access         []AccessEntry `json:"access,omitzero"`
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
	receipt, err := accessReceipt(r.Access)
	if err != nil {
		return "", err
	}
	var id, org, name, previous string
	err = tx.QueryRowContext(ctx, `SELECT id,organization_id,name,coalesce(a.registration,'') FROM workspaces w
    LEFT JOIN workspace_access a ON a.workspace_id=w.id WHERE registered_by=? AND request_id=?`, user, r.RequestID).Scan(&id, &org, &name, &previous)
	if err == nil {
		if org != r.OrganizationID || name != r.Name || previous != receipt {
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
	if r.Access != nil {
		if err = writeAccess(ctx, tx, user, id, r.Access, receipt); err != nil {
			// The insert is rolled back. A lookup or replay error above is
			// ambiguous and must never invite the client to discard its copy.
			return "", errors.Join(ErrRegistrationRejected, err)
		}
		if len(r.Access) > 0 {
			if _, err = tx.ExecContext(ctx, "INSERT INTO pending_access VALUES(?)", id); err != nil {
				return "", err
			}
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

// A viewer of a whole space can retain a separate, stronger document edit
// grant. Do not expand that exception to the rest of the workspace.
const accessible = `WITH full_access AS (
    SELECT workspace_id,CASE WHEN max(role='owner') THEN 'owner'
        WHEN max(role='editor') THEN 'editor' ELSE 'viewer' END AS role,
        max(internal) AND NOT max(role='owner') AS inherited
        FROM workspace_paths WHERE user_id=?1 GROUP BY workspace_id
), access(id,source,document,role,inherited) AS (
    SELECT workspace_id,workspace_id,'',role,inherited FROM full_access
    UNION ALL
    SELECT g.id,g.workspace_id,g.document,g.role,0 FROM grants g
        LEFT JOIN full_access f ON f.workspace_id=g.workspace_id
        WHERE g.user_id=?1 AND g.document<>'' AND (f.role IS NULL OR (f.role='viewer' AND g.role='editor'))
) SELECT a.id,w.id,a.document,w.organization_id,
     CASE WHEN a.document='' THEN coalesce(d.display_name,w.name) ELSE '' END,
     w.registered_by,coalesce(d.revision,0),coalesce(d.deleted,0),a.role,a.inherited,` + publicEmail + `,
     a.role='owner' AND EXISTS(SELECT 1 FROM legacy_bindings b WHERE b.workspace_id=w.id AND b.user_id=?1),w.rowid,
     EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=w.id),
     EXISTS(SELECT 1 FROM pending_access WHERE workspace_id=w.id)
     FROM access a JOIN workspaces w ON w.id=a.source JOIN users u ON u.id=?1
     LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
     WHERE (a.role='owner' OR coalesce(d.deleted,0)=0)
       AND NOT EXISTS(SELECT 1 FROM purged_workspaces p WHERE p.id=w.id)`

func scanWorkspace(row interface{ Scan(...any) error }) (Workspace, error) {
	var ws Workspace
	err := row.Scan(&ws.ID, &ws.SourceID, &ws.DocumentID, &ws.OrganizationID, &ws.Name, &ws.RegisteredBy,
		&ws.Revision, &ws.Deleted, &ws.Role, &ws.Inherited, &ws.Email, &ws.CanMigrateLocalV2, &ws.RegistrationOrder,
		&ws.ExplicitAccess, &ws.PendingAccess)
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

// The public ID may be a document projection. The transfer record always
// belongs to the source workspace.
func (s *Store) WasTransferred(ctx context.Context, source string) (bool, error) {
	var moved bool
	err := s.db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM managed_moves WHERE workspace=?)", source).Scan(&moved)
	return moved, err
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
            UNION ALL SELECT 1 FROM (SELECT workspace_id FROM grants WHERE user_id=?1
               UNION SELECT workspace_id FROM workspace_paths WHERE user_id=?1) g JOIN workspaces w ON w.id=g.workspace_id
            LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
            WHERE w.organization_id=?2 AND coalesce(d.deleted,0)=0 LIMIT 1`, user, org).Scan(&member); err != nil {
			return nil, err
		}
	}
	// Earlier memberships or grants may disappear between pages. Only document
	// grants share a registration order and need a second key.
	rows, err := s.db.QueryContext(ctx, accessible+`
        AND (?2='' OR w.organization_id=?2)
        AND (w.rowid>?3 OR (w.rowid=?3 AND a.document<>'' AND a.id>?4))
        ORDER BY w.rowid,a.document<>'',a.id LIMIT ?5 OFFSET ?6`,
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
