package catalog

import (
	"context"
	"database/sql"
	"time"
)

// A pending invitation never participates in workspace_paths. The original
// manager must still control this live workspace in the same organization.
const managedInvitationSpace = `
    JOIN memberships m ON m.organization_id=w.organization_id AND m.role='admin'
    LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
    WHERE coalesce(d.deleted,0)=0
      AND NOT EXISTS(SELECT 1 FROM pending_access WHERE workspace_id=w.id)
      AND NOT EXISTS(SELECT 1 FROM purged_workspaces WHERE id=w.id)
      AND NOT EXISTS(SELECT 1 FROM organization_blocks WHERE organization_id=w.organization_id AND user_id=m.user_id)`

func invitationManager(ctx context.Context, tx *sql.Tx, actor, workspace string) (string, error) {
	var org string
	err := tx.QueryRowContext(ctx, "SELECT w.organization_id FROM workspaces w"+managedInvitationSpace+
		" AND w.id=? AND m.user_id=?", workspace, actor).Scan(&org)
	return org, err
}

const invitationConflict = `EXISTS(SELECT 1 FROM organization_blocks WHERE organization_id=i.organization_id AND user_id=i.recipient_id)
    OR EXISTS(SELECT 1 FROM workspace_paths WHERE workspace_id=i.workspace_id AND user_id=i.recipient_id)`

const workspaceInvitationQuery = `SELECT i.id,o.id,o.name,i.email,` + publicEmail + `,
        i.role,i.message,i.mail_status,i.created_at,i.expires_at,w.id,coalesce(d.display_name,w.name),0
    FROM workspace_invitations i JOIN workspaces w ON w.id=i.workspace_id AND w.organization_id=i.organization_id
    JOIN organizations o ON o.id=i.organization_id JOIN users u ON u.id=i.inviter_id` + managedInvitationSpace +
	` AND m.user_id=i.inviter_id AND i.expires_at>?2 AND NOT (` + invitationConflict + `)`

// Discard offers to an old address or an already authorized/blocked account.
// A later address owner or removal of access must not make them usable.
func bindWorkspaceInvitations(ctx context.Context, tx *sql.Tx, id string, now time.Time) error {
	_, err := tx.ExecContext(ctx, `DELETE FROM workspace_invitations WHERE recipient_id=?1 AND NOT EXISTS(
        SELECT 1 FROM users r WHERE r.id=?1 AND r.email_verified=1 AND workspace_invitations.email=r.email)`, id)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `UPDATE workspace_invitations SET recipient_id=?1
        WHERE recipient_id IS NULL AND expires_at>?2 AND email=(SELECT email FROM users WHERE id=?1 AND email_verified=1)
          AND NOT EXISTS(SELECT 1 FROM users x WHERE x.email_verified=1 AND x.id<>?1 AND x.email=workspace_invitations.email COLLATE NOCASE)`, id, now.Unix())
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `DELETE FROM workspace_invitations AS i WHERE recipient_id=? AND (`+invitationConflict+`)`, id)
	return err
}

func (s *Store) WorkspaceInvitations(ctx context.Context, actor, workspace string, now time.Time) ([]Invitation, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if _, err = invitationManager(ctx, tx, actor, workspace); err != nil {
		return nil, err
	}
	return listInvitations(ctx, tx, now, workspaceInvitationQuery+" AND i.workspace_id=?3", "", now.Unix(), workspace)
}

func (s *Store) ReceivedWorkspaceInvitations(ctx context.Context, actor string, now time.Time) ([]Invitation, error) {
	return listInvitations(ctx, s.db, now, workspaceInvitationQuery+verifiedRecipient, actor, now.Unix())
}

func addressedWorkspaceInvitation(ctx context.Context, tx *sql.Tx, actor, id string, now time.Time) (Invitation, error) {
	row := tx.QueryRowContext(ctx, workspaceInvitationQuery+verifiedRecipient+" AND i.id=?3", actor, now.Unix(), id)
	return scanInvitation(row, now)
}

func (s *Store) AcceptWorkspaceInvitation(ctx context.Context, actor, id string, now time.Time, published func(string) (bool, error)) (string, GrantChange, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", GrantChange{}, err
	}
	defer tx.Rollback()
	i, err := addressedWorkspaceInvitation(ctx, tx, actor, id, now)
	if err != nil {
		return "", GrantChange{}, err
	}
	live, err := published(i.WorkspaceID)
	if err != nil {
		return "", GrantChange{}, err
	}
	if !live {
		return "", GrantChange{}, sql.ErrNoRows
	}
	// Only this path consumes a pending invitation before writing the grant.
	// A failed grant rolls the invitation back along with it.
	if _, err = tx.ExecContext(ctx, "DELETE FROM workspace_invitations WHERE id=?", id); err != nil {
		return "", GrantChange{}, err
	}
	change := GrantChange{UserID: actor}
	if err = change.putGrant(ctx, tx, i.WorkspaceID, "", string(i.Role), nil); err != nil {
		return "", GrantChange{}, err
	}
	return i.WorkspaceID, change, tx.Commit()
}

func (s *Store) DeclineWorkspaceInvitation(ctx context.Context, actor, id string, now time.Time) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = addressedWorkspaceInvitation(ctx, tx, actor, id, now); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM workspace_invitations WHERE id=?", id); err != nil {
		return err
	}
	return tx.Commit()
}
