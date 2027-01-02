package catalog

import (
	"context"
	"database/sql"
	"time"
)

type InvitationRole string

const (
	InviteViewer InvitationRole = "viewer"
	InviteEditor InvitationRole = "editor"
	InviteMember InvitationRole = "member"
	InviteAdmin  InvitationRole = "admin"
)

type Invitation struct {
	WorkspaceID      string         `json:"workspaceID,omitempty"`
	WorkspaceName    string         `json:"workspaceName,omitempty"`
	Role             InvitationRole `json:"role"`
	ID               string         `json:"id"`
	OrganizationID   string         `json:"organizationID"`
	OrganizationName string         `json:"organizationName"`
	Email            string         `json:"email"`
	InviterEmail     string         `json:"inviterEmail"`
	Message          string         `json:"message,omitempty"`
	MailStatus       string         `json:"mailStatus"`
	MailFailure      string         `json:"mailFailure,omitempty"` // Populated only in the development workspace manager response.
	ExpiresAt        int64          `json:"expiresAt"`
	ReplacesShares   bool           `json:"replacesShares"`
}

// Parameter 1 is the recipient's authenticated ID, or empty for admin views.
// Only the recipient sees whether accepting would replace direct grants.
const invitationQuery = `SELECT i.id,o.id,o.name,i.email,` + publicEmail + `,
        i.role,i.message,i.mail_status,i.created_at,i.expires_at,'','',EXISTS(
            SELECT 1 FROM grants g JOIN workspaces w ON w.id=g.workspace_id
            WHERE g.user_id=?1 AND w.organization_id=i.organization_id
              AND NOT EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=w.id))
    FROM organization_invitations i JOIN organizations o ON o.id=i.organization_id
    JOIN users u ON u.id=i.inviter_id
    JOIN memberships m ON m.user_id=i.inviter_id AND m.organization_id=i.organization_id
    WHERE i.expires_at>?2 AND m.role='admin' AND o.personal_for_user_id IS NULL`

// An invitee must still own the same unambiguous verified address, including
// on a different device or after another sign-in changed a user's email.
const verifiedRecipient = ` AND i.recipient_id=?1 AND EXISTS(
        SELECT 1 FROM users r WHERE r.id=?1 AND r.email_verified=1 AND i.email=r.email
        AND NOT EXISTS(SELECT 1 FROM users x WHERE x.email_verified=1 AND i.email=x.email AND x.id<>?1))`

const addressedToActor = verifiedRecipient + ` AND NOT EXISTS(SELECT 1 FROM memberships a WHERE a.organization_id=i.organization_id AND a.user_id=?1)`

func scanInvitation(row interface{ Scan(...any) error }, now time.Time) (Invitation, error) {
	var i Invitation
	var createdAt int64
	err := row.Scan(&i.ID, &i.OrganizationID, &i.OrganizationName, &i.Email, &i.InviterEmail,
		&i.Role, &i.Message, &i.MailStatus, &createdAt, &i.ExpiresAt, &i.WorkspaceID, &i.WorkspaceName, &i.ReplacesShares)
	// A process interruption after committing the invite must not leave the
	// UI permanently waiting for a delivery callback.
	if i.MailStatus == "sending" && createdAt <= now.Add(-2*time.Minute).Unix() {
		i.MailStatus = "failed"
	}
	return i, err
}

func listInvitations(ctx context.Context, db queryer, now time.Time, query string, args ...any) ([]Invitation, error) {
	rows, err := db.QueryContext(ctx, query+" ORDER BY i.created_at DESC,i.id LIMIT ?", append(args, MaxMembers+1)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	list := []Invitation{}
	for rows.Next() {
		if len(list) >= MaxMembers {
			return nil, ErrLimit
		}
		i, err := scanInvitation(rows, now)
		if err != nil {
			return nil, err
		}
		list = append(list, i)
	}
	return list, rows.Err()
}

func (s *Store) OrganizationInvitations(ctx context.Context, actor, org string, now time.Time) ([]Invitation, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err = authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return nil, err
	}
	return listInvitations(ctx, tx, now, invitationQuery+" AND i.organization_id=?3", "", now.Unix(), org)
}

func (s *Store) ReceivedInvitations(ctx context.Context, actor string, now time.Time) ([]Invitation, error) {
	return listInvitations(ctx, s.db, now, invitationQuery+addressedToActor, actor, now.Unix())
}

func (s *Store) AcceptInvitation(ctx context.Context, actor, id string, replaceShares bool, now time.Time) (string, MembershipChange, error) {
	var change MembershipChange
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", change, err
	}
	defer tx.Rollback()
	i, err := addressedInvitation(ctx, tx, actor, id, now)
	if err != nil {
		return "", change, err
	}
	if i.ReplacesShares && !replaceShares {
		return "", change, ErrConflict
	}
	org := i.OrganizationID
	if err = addMember(ctx, tx, org, actor, i.Role); err != nil {
		return "", change, err
	}
	// A previous address may also have received an invitation to this
	// organization. It must not allow rejoining after removal.
	if _, err = tx.ExecContext(ctx, "DELETE FROM organization_invitations WHERE organization_id=? AND recipient_id=?", org, actor); err != nil {
		return "", change, err
	}
	change.UserID = actor
	change.Workspaces, err = replaceGrants(ctx, tx, org, actor, false)
	if err != nil {
		return "", change, err
	}
	change.Members, err = organizationMembers(ctx, tx, actor, org)
	if err != nil {
		return "", change, err
	}
	return org, change, tx.Commit()
}

func (s *Store) DeclineInvitation(ctx context.Context, actor, id string, now time.Time) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = addressedInvitation(ctx, tx, actor, id, now); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM organization_invitations WHERE id=?", id); err != nil {
		return err
	}
	return tx.Commit()
}

// All checks and consumption happen under a single immediate transaction.
// A stale acceptance cannot consume a later invitation to the same address.
func addressedInvitation(ctx context.Context, tx *sql.Tx, actor, id string, now time.Time) (Invitation, error) {
	row := tx.QueryRowContext(ctx, invitationQuery+addressedToActor+" AND i.id=?3", actor, now.Unix(), id)
	return scanInvitation(row, now)
}
