package catalog

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json/v2"
	"errors"
	"fmt"
)

var ErrUnregisteredEmail = fmt.Errorf("unregistered email: %w", sql.ErrNoRows)

// Existing personal shares carry their workspace-scoped grant ID. Only new
// invitations resolve an address. Team names are display-only.
type AccessEntry struct {
	GrantID        string `json:"grantID,omitempty"`
	OrganizationID string `json:"organizationID,omitempty"`
	Name           string `json:"name,omitempty"`
	Email          string `json:"email,omitempty"`
	Role           string `json:"role"`
}

type WorkspaceAccess struct {
	Preview                string         `json:"preview,omitempty"`
	Effects                []AccessEffect `json:"effects,omitzero"`
	Revision               string         `json:"revision"`
	Access                 []AccessEntry  `json:"access"`
	TransferID             string         `json:"transferID,omitempty"`
	TransferOrganizationID string         `json:"transferOrganizationID,omitempty"`
}

func accessReceipt(entries []AccessEntry) (string, error) {
	if entries == nil {
		return "", nil
	}
	data, err := json.Marshal(entries)
	if err != nil {
		return "", err
	}
	digest := sha256.Sum256(data)
	return hex.EncodeToString(digest[:]), nil
}

// The revision commits to identities, roles and direct document grants without
// exposing membership lists or the intersection of two teams to the caller.
func readAccess(ctx context.Context, tx *sql.Tx, source string) (WorkspaceAccess, error) {
	out := WorkspaceAccess{Access: []AccessEntry{}}
	rows, err := tx.QueryContext(ctx, `
        SELECT * FROM (
        SELECT o.id AS team,o.name AS label,'' AS address,g.role,'' AS grant_id FROM organization_grants g JOIN organizations o ON o.id=g.organization_id
        WHERE g.workspace_id=?1
        UNION ALL
        SELECT o.id,o.name,'','editor','' FROM workspaces w JOIN organizations o ON o.id=w.organization_id
        WHERE w.id=?1 AND o.personal_for_user_id IS NULL
            AND NOT EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=w.id)
        UNION ALL
        SELECT '','',`+publicEmail+`,g.role,g.id FROM grants g JOIN users u ON u.id=g.user_id
        WHERE g.workspace_id=?1 AND g.document=''
        ) ORDER BY team='',label,team,address,grant_id LIMIT ?2`, source, MaxGrants+MaxOrganizations+1)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	for rows.Next() {
		var row AccessEntry
		if err := rows.Scan(&row.OrganizationID, &row.Name, &row.Email, &row.Role, &row.GrantID); err != nil {
			return out, err
		}
		if len(out.Access) >= MaxGrants+MaxOrganizations {
			return out, ErrLimit
		}
		out.Access = append(out.Access, row)
	}
	if err := rows.Err(); err != nil {
		return out, err
	}
	var audience, manager string
	err = tx.QueryRowContext(ctx, `SELECT w.organization_id,(SELECT json_group_array(json_array(id,role,user_id,address) ORDER BY id,user_id)
        FROM (SELECT g.id,g.role,g.user_id,u.email AS address FROM grants g JOIN users u ON u.id=g.user_id WHERE g.workspace_id=?1
            UNION ALL SELECT p.scope,p.role,p.user_id,'' FROM workspace_paths p WHERE p.workspace_id=?1))
        FROM workspaces w WHERE w.id=?1`, source).Scan(&manager, &audience)
	if err != nil {
		return out, err
	}
	signature, err := accessReceipt(out.Access)
	if err != nil {
		return out, err
	}
	digest := sha256.Sum256([]byte(source + "/" + manager + "/" + signature + "/" + audience))
	out.Revision = hex.EncodeToString(digest[:])
	out.TransferOrganizationID, out.TransferID, err = pendingTransfer(ctx, tx, source)
	return out, err
}

// For a write, authorize the manager, compare the previous state, update all
// routes and re-read the result under the same immediate transaction.
func (s *Store) Access(ctx context.Context, user, source string, update *WorkspaceAccess, preview bool) (WorkspaceAccess, error) {
	var out WorkspaceAccess
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return out, err
	}
	defer tx.Rollback()
	var admin string
	err = tx.QueryRowContext(ctx, `SELECT m.user_id FROM memberships m JOIN workspaces w ON w.organization_id=m.organization_id
      LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
      WHERE w.id=? AND m.user_id=? AND m.role='admin' AND coalesce(d.deleted,0)=0`, source, user).Scan(&admin)
	if err != nil {
		return out, err
	}
	out, err = readAccess(ctx, tx, source)
	if err != nil || update == nil {
		return out, err
	}
	if update.Access == nil || update.Revision != out.Revision {
		return out, ErrConflict
	}
	if !preview && update.Preview == "" {
		return out, ErrConflict
	}
	before, err := readAudience(ctx, tx, source, user)
	if err != nil {
		return out, err
	}
	if err := writeAccess(ctx, tx, user, source, update.Access, ""); err != nil {
		if update.Preview != "" && errors.Is(err, sql.ErrNoRows) {
			return out, ErrConflict
		}
		return out, err
	}
	next, err := readAccess(ctx, tx, source)
	if err != nil {
		return out, err
	}
	if err := previewAccess(ctx, tx, user, source, &out, before, next); err != nil {
		return out, err
	}
	if preview {
		return out, tx.Rollback()
	}
	if update.Preview != out.Preview {
		return out, ErrConflict
	}
	return next, tx.Commit()
}

func writeAccess(ctx context.Context, tx *sql.Tx, actor, source string, entries []AccessEntry, receipt string) error {
	if len(entries) > MaxGrants+MaxOrganizations {
		return ErrLimit
	}
	teams, people := map[string]string{}, map[string]string{}
	for _, e := range entries {
		if (e.Role != "viewer" && e.Role != "editor") || (e.Email == "") == (e.OrganizationID == "") {
			return ErrConflict
		}
		if e.OrganizationID != "" {
			if e.GrantID != "" || teams[e.OrganizationID] != "" {
				return ErrConflict
			}
			teams[e.OrganizationID] = e.Role
			continue
		}
		id, err := accessRecipient(ctx, tx, source, actor, e)
		if err != nil {
			return err
		}
		if people[id] != "" {
			return ErrConflict
		}
		people[id] = e.Role
	}
	if len(teams) > MaxOrganizations || len(people) > MaxGrants {
		return ErrLimit
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO workspace_access(workspace_id,registration) VALUES(?,?)
       ON CONFLICT(workspace_id) DO NOTHING`, source, receipt); err != nil {
		return err
	}
	retained, err := json.Marshal(teams)
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM organization_grants WHERE workspace_id=?
        AND organization_id NOT IN (SELECT key FROM json_each(?))`, source, string(retained)); err != nil {
		return err
	}
	for id, role := range teams {
		if err := writeTeam(ctx, tx, actor, source, id, role); err != nil {
			return err
		}
	}
	retained, err = json.Marshal(people)
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM grants WHERE workspace_id=? AND document=''
        AND user_id NOT IN (SELECT key FROM json_each(?))`, source, string(retained)); err != nil {
		return err
	}
	for id, role := range people {
		change := GrantChange{UserID: id}
		if err := change.putGrant(ctx, tx, source, "", role, nil); err != nil {
			return err
		}
	}
	return nil
}

func accessRecipient(ctx context.Context, tx *sql.Tx, source, actor string, entry AccessEntry) (string, error) {
	if entry.GrantID != "" {
		var id, address string
		err := tx.QueryRowContext(ctx, `SELECT u.id,`+publicEmail+` FROM grants g JOIN users u ON u.id=g.user_id
            WHERE g.workspace_id=? AND g.document='' AND g.id=?`, source, entry.GrantID).Scan(&id, &address)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && entry.Email != address) {
			return "", ErrConflict
		}
		return id, err
	}
	id, err := recipient(ctx, tx, entry.Email)
	if errors.Is(err, sql.ErrNoRows) {
		return "", ErrUnregisteredEmail
	}
	if err != nil {
		return "", err
	}
	var existing bool
	err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM grants
        WHERE workspace_id=? AND document='' AND user_id=?)`, source, id).Scan(&existing)
	if err != nil {
		return "", err
	}
	if existing || id == actor {
		return "", ErrConflict
	}
	return id, nil
}

func writeTeam(ctx context.Context, tx *sql.Tx, actor, source, id, role string) error {
	// A manager who left a team may retain or revoke its existing grant,
	// but cannot invite a team by guessing its ID or expand its privileges.
	var allowed, full bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM organizations o
        WHERE o.id=?1 AND o.personal_for_user_id IS NULL AND (
            EXISTS(SELECT 1 FROM memberships WHERE user_id=?2 AND organization_id=?1)
            OR EXISTS(SELECT 1 FROM organization_grants WHERE workspace_id=?3 AND organization_id=?1
                AND (role=?4 OR ?4='viewer')))),
        (SELECT count(*) FROM organization_grants g WHERE organization_id=?1 AND workspace_id<>?3
        AND NOT EXISTS(SELECT 1 FROM purged_workspaces p WHERE p.id=g.workspace_id))>=?5`, id, actor, source, role, MaxSpaces).Scan(&allowed, &full)
	if err != nil {
		return err
	}
	if !allowed {
		return sql.ErrNoRows
	}
	if full {
		return ErrLimit
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO organization_grants(workspace_id,organization_id,role) VALUES(?,?,?)
        ON CONFLICT(workspace_id,organization_id) DO UPDATE SET role=excluded.role`, source, id, role)
	return err
}

// A retry after a lost seed response is idempotent. Restore can distinguish
// an as-yet unpublished registration from a missing shared event log.
func (s *Store) ConfirmAccess(ctx context.Context, source string) error {
	_, err := s.db.ExecContext(ctx, "DELETE FROM pending_access WHERE workspace_id=?", source)
	return err
}

// Even a team with no current external members can admit new ones later.
func (s *Store) ExternalTeamAccess(ctx context.Context, source string) (bool, error) {
	var shared bool
	err := s.db.QueryRowContext(ctx, `SELECT EXISTS(
        SELECT 1 FROM organization_grants g JOIN workspaces w ON w.id=g.workspace_id
        WHERE g.workspace_id=? AND g.organization_id<>w.organization_id)`, source).Scan(&shared)
	return shared, err
}
