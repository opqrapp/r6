package catalog

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const invitationLifetime = 7 * 24 * time.Hour

var ErrInvalidInvitationRole = errors.New("invalid invitation role")
var ErrInvalidInvitationMessage = errors.New("invalid invitation message")

func NormalizeInvitationMessage(message string) (string, error) {
	message = strings.ReplaceAll(message, "\r\n", "\n")
	if !utf8.ValidString(message) || strings.IndexFunc(message, func(r rune) bool {
		return r != '\n' && unicode.IsControl(r)
	}) >= 0 {
		return "", ErrInvalidInvitationMessage
	}
	message = strings.TrimSpace(message)
	if utf8.RuneCountInString(message) > 240 {
		return "", ErrInvalidInvitationMessage
	}
	return message, nil
}

func (s *Store) CreateInvitation(ctx context.Context, actor, org, email string, now time.Time) (Invitation, bool, error) {
	return s.CreateInvitationWithMessage(ctx, actor, org, email, "", InviteMember, now)
}

// Retries keep the original message and expiry. Only a new invitation triggers delivery.
func (s *Store) CreateInvitationWithMessage(ctx context.Context, actor, org, email, message string, role InvitationRole, now time.Time) (Invitation, bool, error) {
	if role != InviteMember && role != InviteAdmin {
		return Invitation{}, false, ErrInvalidInvitationRole
	}
	message, err := NormalizeInvitationMessage(message)
	if err != nil {
		return Invitation{}, false, err
	}
	return s.prepareInvitation(ctx, actor, org, email, message, "", role, now)
}

func (s *Store) ResendInvitation(ctx context.Context, actor, org, id string, now time.Time) (Invitation, error) {
	i, _, err := s.prepareInvitation(ctx, actor, org, "", "", id, "", now)
	return i, err
}

func (s *Store) prepareInvitation(ctx context.Context, actor, org, email, message, priorID string, role InvitationRole, now time.Time) (Invitation, bool, error) {
	if (email == "") == (priorID == "") {
		return Invitation{}, false, ErrConflict
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Invitation{}, false, err
	}
	defer tx.Rollback()
	if err = authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return Invitation{}, false, err
	}

	var bound string
	if priorID != "" {
		err = tx.QueryRowContext(ctx, `DELETE FROM organization_invitations
            WHERE organization_id=? AND id=? AND expires_at>? RETURNING email,coalesce(recipient_id,''),message,role`,
			org, priorID, now.Unix()).Scan(&email, &bound, &message, &role)
		if err != nil {
			return Invitation{}, false, err
		}
	}
	user, err := recipient(ctx, tx, email)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return Invitation{}, false, err
	}
	if bound != "" && user != bound {
		return Invitation{}, false, ErrConflict
	}
	if priorID == "" {
		row := tx.QueryRowContext(ctx, invitationQuery+" AND i.organization_id=?3 AND i.email=?4", "", now.Unix(), org, email)
		i, err := scanInvitation(row, now)
		if err == nil && i.Role != role {
			return Invitation{}, false, ErrConflict
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return i, false, err
		}
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM organization_invitations WHERE expires_at<=?", now.Unix()); err != nil {
		return Invitation{}, false, err
	}
	if err = invitationCapacity(ctx, tx, org, user, email); err != nil {
		return Invitation{}, false, err
	}
	id, err := newID()
	if err != nil {
		return Invitation{}, false, err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO organization_invitations
        (id,organization_id,inviter_id,recipient_id,email,created_at,expires_at,mail_status,message,role)
        VALUES(?,?,?,nullif(?,''),?,?,?,'sending',?,?)`,
		id, org, actor, user, email, now.Unix(), now.Add(invitationLifetime).Unix(), message, role)
	if err != nil {
		return Invitation{}, false, err
	}
	i, err := scanInvitation(tx.QueryRowContext(ctx, invitationQuery+" AND i.id=?3", "", now.Unix(), id), now)
	if err != nil {
		return Invitation{}, false, err
	}
	err = tx.Commit()
	return i, err == nil, err
}

// Reserve one seat per pending invitation without consuming any of the
// recipient's organization limit until they accept.
func invitationCapacity(ctx context.Context, tx *sql.Tx, org, user, email string) error {
	var members, pending, inbox int
	var duplicate bool
	err := tx.QueryRowContext(ctx, `SELECT count(*),count(*) FILTER(WHERE user_id=?1),
        (SELECT count(*) FROM organization_invitations WHERE organization_id=?2),
        (SELECT count(*) FROM organization_invitations WHERE email=?3)
        FROM memberships WHERE organization_id=?2`, user, org, email).Scan(&members, &duplicate, &pending, &inbox)
	if err != nil {
		return err
	}
	if duplicate {
		return ErrConflict
	}
	if members+pending >= MaxMembers || inbox >= MaxMembers {
		return ErrLimit
	}
	return nil
}

// Each send gets a fresh ID. Late or duplicated callbacks have no effect.
func (s *Store) FinishInvitationMail(ctx context.Context, id, status string) error {
	if status != "sent" && status != "failed" && status != "disabled" {
		return ErrConflict
	}
	_, err := s.db.ExecContext(ctx, `UPDATE organization_invitations SET mail_status=?
        WHERE id=? AND mail_status='sending'`, status, id)
	return err
}

func (s *Store) CancelInvitation(ctx context.Context, actor, org, id string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return err
	}
	err = tx.QueryRowContext(ctx, `DELETE FROM organization_invitations
        WHERE organization_id=? AND id=? RETURNING id`, org, id).Scan(&id)
	if err != nil {
		return err
	}
	return tx.Commit()
}
