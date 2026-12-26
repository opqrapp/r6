package catalog

import (
	"context"
	"database/sql"
	"errors"
)

const MaxOrganizations = 64

// The receipt table is additive. Invitations themselves never enter a backup.
const teamSchema = `
CREATE TABLE IF NOT EXISTS team_registrations (
    creator TEXT NOT NULL REFERENCES users(id),
    request_id TEXT NOT NULL,
    organization_id TEXT UNIQUE NOT NULL REFERENCES organizations(id),
    PRIMARY KEY(creator,request_id)
) STRICT;
CREATE INDEX IF NOT EXISTS members_by_org ON memberships(organization_id,user_id);
`

type Team struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type InvitePreview struct {
	Team
	InviterEmail string `json:"inviterEmail"`
}

func (s *Store) CreateTeam(ctx context.Context, user, requestID, name string) (Team, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Team{}, err
	}
	defer tx.Rollback()
	var team Team
	var member bool
	err = tx.QueryRowContext(ctx, `SELECT o.id,o.name,m.user_id IS NOT NULL
		FROM team_registrations t JOIN organizations o ON t.organization_id=o.id
		LEFT JOIN memberships m ON m.organization_id=o.id AND m.user_id=t.creator
		WHERE t.creator=? AND t.request_id=?`, user, requestID).Scan(&team.ID, &team.Name, &member)
	if err == nil {
		if !member {
			return Team{}, sql.ErrNoRows
		}
		if team.Name != name {
			return Team{}, ErrConflict
		}
		return team, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return Team{}, err
	}
	id, err := newID()
	if err != nil {
		return Team{}, err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO organizations(id,name,personal_for_user_id) VALUES(?,?,NULL)", id, name); err != nil {
		return Team{}, err
	}
	if err := addTeamMember(ctx, tx, user, id); err != nil {
		return Team{}, err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO team_registrations(creator,request_id,organization_id) VALUES(?,?,?)", user, requestID, id); err != nil {
		return Team{}, err
	}
	return Team{ID: id, Name: name}, tx.Commit()
}

func addTeamMember(ctx context.Context, tx *sql.Tx, user, team string) error {
	var joined bool
	var organizations, members int
	if err := tx.QueryRowContext(ctx, `SELECT
		EXISTS(SELECT 1 FROM memberships WHERE user_id=? AND organization_id=?),
		(SELECT count(*) FROM memberships WHERE user_id=?),
		(SELECT count(*) FROM memberships WHERE organization_id=?)`,
		user, team, user, team).Scan(&joined, &organizations, &members); err != nil {
		return err
	}
	if joined {
		return ErrConflict
	}
	if organizations >= MaxOrganizations || members >= MaxMembers {
		return ErrLimit
	}
	_, err := tx.ExecContext(ctx, "INSERT INTO memberships(user_id,organization_id,role) VALUES(?,?,'admin')", user, team)
	return err
}

// Only the recorded creator of a new team can change membership. Admin
// access to a personal or pre-existing organization never implies this right.
const previewQuery = `SELECT o.id,o.name,u.email
	FROM organizations o JOIN memberships m ON m.organization_id=o.id
	JOIN team_registrations t ON t.organization_id=o.id AND t.creator=m.user_id
	JOIN users u ON u.id=m.user_id
	WHERE o.id=? AND o.personal_for_user_id IS NULL AND m.user_id=? AND m.role='admin'`

func (s *Store) PreviewTeam(ctx context.Context, team, inviter string) (InvitePreview, error) {
	var p InvitePreview
	err := s.db.QueryRowContext(ctx, previewQuery, team, inviter).Scan(&p.ID, &p.Name, &p.InviterEmail)
	return p, err
}

func (s *Store) JoinTeam(ctx context.Context, user, team, inviter string) (Team, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Team{}, err
	}
	defer tx.Rollback()
	// The inviter may have lost access since issuing the code or showing the preview.
	var p InvitePreview
	if err := tx.QueryRowContext(ctx, previewQuery, team, inviter).Scan(&p.ID, &p.Name, &p.InviterEmail); err != nil {
		return Team{}, err
	}
	if err := addTeamMember(ctx, tx, user, team); err != nil {
		return Team{}, err
	}
	return p.Team, tx.Commit()
}

func (s *Store) RemoveTeamMember(ctx context.Context, team, creator, user string) ([]string, bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, false, err
	}
	defer tx.Rollback()
	var p InvitePreview
	if err := tx.QueryRowContext(ctx, previewQuery, team, creator).Scan(&p.ID, &p.Name, &p.InviterEmail); err != nil {
		return nil, false, err
	}
	if creator == user {
		return nil, false, ErrConflict
	}
	result, err := tx.ExecContext(ctx, "DELETE FROM memberships WHERE organization_id=? AND user_id=?", team, user)
	if err != nil {
		return nil, false, err
	}
	removed, err := result.RowsAffected()
	if err != nil || removed == 0 {
		return nil, false, err
	}
	ids, err := workspaceIDs(ctx, tx, team)
	if err != nil {
		return nil, false, err
	}
	err = tx.Commit()
	return ids, err == nil, err
}
