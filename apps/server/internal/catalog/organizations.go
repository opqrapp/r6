package catalog

import (
	"context"
	"database/sql"
	"errors"
)

// Even with every space published and the maximum number of direct grants,
// a member's workspace list stays below the desktop's 10,000 entry limit.
const (
	MaxOrganizations = 32
	MaxMembers       = 128
)

var ErrReadOnly = errors.New("read-only")

func membershipCapacity(ctx context.Context, tx *sql.Tx, user string) error {
	var count int
	if err := tx.QueryRowContext(ctx, "SELECT count(*) FROM memberships WHERE user_id=?", user).Scan(&count); err != nil {
		return err
	}
	if count >= MaxOrganizations {
		return ErrLimit
	}
	return nil
}

func (s *Store) CreateOrganization(ctx context.Context, actor, name string) (Organization, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Organization{}, err
	}
	defer tx.Rollback()
	org, err := createOrganization(ctx, tx, actor, name)
	if err != nil {
		return Organization{}, err
	}
	return org, tx.Commit()
}

func createOrganization(ctx context.Context, tx *sql.Tx, actor, name string) (Organization, error) {
	var duplicate bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM memberships m
        JOIN organizations o ON o.id=m.organization_id
        WHERE m.user_id=? AND m.role='admin' AND o.name=? COLLATE NOCASE)`, actor, name).Scan(&duplicate)
	if err != nil {
		return Organization{}, err
	}
	if duplicate {
		return Organization{}, ErrConflict
	}
	if err := membershipCapacity(ctx, tx, actor); err != nil {
		return Organization{}, err
	}
	id, err := newID()
	if err != nil {
		return Organization{}, err
	}
	if _, err := tx.ExecContext(ctx, "INSERT INTO organizations(id,name) VALUES(?,?)", id, name); err != nil {
		return Organization{}, err
	}
	_, err = tx.ExecContext(ctx, "INSERT INTO memberships(user_id,organization_id,role) VALUES(?,?,'admin')", actor, id)
	if err != nil {
		return Organization{}, err
	}
	return Organization{ID: id, Name: name, Role: "admin"}, nil
}

// Read authorization in the same immediate transaction as the change.
// Only an ordinary member may leave. Personal organizations are immutable.
func authorizeOrganizationChange(ctx context.Context, tx *sql.Tx, actor, org string, leaving bool) error {
	var role string
	var personal bool
	err := tx.QueryRowContext(ctx, `SELECT m.role,o.personal_for_user_id IS NOT NULL
        FROM memberships m JOIN organizations o ON o.id=m.organization_id
        WHERE m.user_id=? AND m.organization_id=?`, actor, org).Scan(&role, &personal)
	if err != nil {
		return err
	}
	if personal || (role != "admin" && !leaving) {
		return ErrReadOnly
	}
	return nil
}

func (s *Store) DeleteOrganization(ctx context.Context, actor, org string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return err
	}
	// An unpublished registration may have pending edits on another Mac.
	var active bool
	err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM workspaces w
        LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
        WHERE w.organization_id=? AND coalesce(d.deleted,0)=0)`, org).Scan(&active)
	if err != nil {
		return err
	}
	if active {
		return ErrConflict
	}
	// Keep trashed data and its foreign keys, without any path to reopen it.
	for _, statement := range []string{
		"DELETE FROM grants WHERE workspace_id IN (SELECT id FROM workspaces WHERE organization_id=?)",
		"DELETE FROM organization_agents WHERE organization_id=?",
		"DELETE FROM memberships WHERE organization_id=?",
		"DELETE FROM organizations WHERE id=?1 AND NOT EXISTS(SELECT 1 FROM workspaces WHERE organization_id=?1)",
	} {
		if _, err := tx.ExecContext(ctx, statement, org); err != nil {
			return err
		}
	}
	return tx.Commit()
}
