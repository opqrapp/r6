package catalog

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

// Only an address without a verified account can start a new pending share.
// Check the access preview again here, including a concurrent signup.
func (s *Store) CreateWorkspaceInvitation(ctx context.Context, actor, workspace, email, message string, role InvitationRole, now time.Time, revision string) (Invitation, bool, error) {
	if role != InviteViewer && role != InviteEditor {
		return Invitation{}, false, ErrInvalidInvitationRole
	}
	if email == "" || revision == "" {
		return Invitation{}, false, ErrConflict
	}
	message, err := NormalizeInvitationMessage(message)
	if err != nil {
		return Invitation{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Invitation{}, false, err
	}
	defer tx.Rollback()
	org, err := invitationManager(ctx, tx, actor, workspace)
	if err != nil {
		return Invitation{}, false, err
	}
	access, err := readAccess(ctx, tx, workspace)
	if err != nil {
		return Invitation{}, false, err
	}
	if access.Revision != revision {
		return Invitation{}, false, ErrConflict
	}
	if _, err = recipient(ctx, tx, email); err == nil {
		return Invitation{}, false, ErrConflict
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return Invitation{}, false, err
	}
	row := tx.QueryRowContext(ctx, workspaceInvitationQuery+" AND i.workspace_id=?3 AND i.email=?4", "", now.Unix(), workspace, email)
	previous, err := scanInvitation(row, now)
	if err == nil && previous.Role != role {
		return Invitation{}, false, ErrConflict
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return previous, false, err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM workspace_invitations WHERE expires_at<=?", now.Unix()); err != nil {
		return Invitation{}, false, err
	}
	var pending, inbox, grants int
	err = tx.QueryRowContext(ctx, `SELECT (SELECT count(*) FROM workspace_invitations WHERE workspace_id=?1),
        (SELECT count(*) FROM workspace_invitations WHERE email=?2),
        (SELECT count(*) FROM grants WHERE workspace_id=?1)`, workspace, email).Scan(&pending, &inbox, &grants)
	if err != nil {
		return Invitation{}, false, err
	}
	if pending+grants >= MaxGrants || inbox >= MaxMembers {
		return Invitation{}, false, ErrLimit
	}
	id, err := newID()
	if err != nil {
		return Invitation{}, false, err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO workspace_invitations
        (id,workspace_id,organization_id,inviter_id,email,created_at,expires_at,mail_status,message,role)
        VALUES(?,?,?,?,?,?,?,'sending',?,?)`, id, workspace, org, actor, email, now.Unix(), now.Add(invitationLifetime).Unix(), message, role)
	if err != nil {
		return Invitation{}, false, err
	}
	invitation, err := commitWorkspaceInvitation(ctx, tx, id, now)
	return invitation, err == nil, err
}

func commitWorkspaceInvitation(ctx context.Context, tx *sql.Tx, id string, now time.Time) (Invitation, error) {
	i, err := scanInvitation(tx.QueryRowContext(ctx, workspaceInvitationQuery+" AND i.id=?3", "", now.Unix(), id), now)
	if err != nil {
		return Invitation{}, err
	}
	return i, tx.Commit()
}

func (s *Store) ResendWorkspaceInvitation(ctx context.Context, actor, workspace, id string, now time.Time) (Invitation, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Invitation{}, err
	}
	defer tx.Rollback()
	if _, err = invitationManager(ctx, tx, actor, workspace); err != nil {
		return Invitation{}, err
	}
	var bound, email string
	err = tx.QueryRowContext(ctx, `SELECT coalesce(recipient_id,''),email FROM workspace_invitations
        WHERE workspace_id=? AND id=? AND expires_at>?`, workspace, id, now.Unix()).Scan(&bound, &email)
	if err != nil {
		return Invitation{}, err
	}
	user, err := recipient(ctx, tx, email)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return Invitation{}, err
	}
	if user != bound {
		return Invitation{}, ErrConflict
	}
	next, err := newID()
	if err != nil {
		return Invitation{}, err
	}
	_, err = tx.ExecContext(ctx, `UPDATE workspace_invitations SET id=?,inviter_id=?,created_at=?,expires_at=?,mail_status='sending'
        WHERE id=?`, next, actor, now.Unix(), now.Add(invitationLifetime).Unix(), id)
	if err != nil {
		return Invitation{}, err
	}
	return commitWorkspaceInvitation(ctx, tx, next, now)
}

func (s *Store) FinishWorkspaceInvitationMail(ctx context.Context, id, status string) error {
	if status != "sent" && status != "failed" && status != "disabled" {
		return ErrConflict
	}
	_, err := s.db.ExecContext(ctx, `UPDATE workspace_invitations SET mail_status=?
        WHERE id=? AND mail_status='sending'`, status, id)
	return err
}

func (s *Store) CancelWorkspaceInvitation(ctx context.Context, actor, workspace, id string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = invitationManager(ctx, tx, actor, workspace); err != nil {
		return err
	}
	err = tx.QueryRowContext(ctx, "DELETE FROM workspace_invitations WHERE workspace_id=? AND id=? RETURNING id", workspace, id).Scan(&id)
	if err != nil {
		return err
	}
	return tx.Commit()
}
