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

func checkOrganizationName(ctx context.Context, tx *sql.Tx, actor, name, except string) error {
	var duplicate bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM memberships m
        JOIN organizations o ON o.id=m.organization_id
        WHERE m.user_id=? AND m.role='admin' AND o.name=? COLLATE NOCASE AND o.id<>?)`, actor, name, except).Scan(&duplicate)
	if err != nil {
		return err
	}
	if duplicate {
		return ErrConflict
	}
	return nil
}

func createOrganization(ctx context.Context, tx *sql.Tx, actor, name string) (Organization, error) {
	if err := checkOrganizationName(ctx, tx, actor, name, ""); err != nil {
		return Organization{}, err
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

func (s *Store) RenameOrganization(ctx context.Context, actor, org, expected, name string) (Organization, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Organization{}, err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return Organization{}, err
	}
	var current string
	if err := tx.QueryRowContext(ctx, "SELECT name FROM organizations WHERE id=?", org).Scan(&current); err != nil {
		return Organization{}, err
	}
	// A retry after a lost response may already have the requested name.
	if current != name {
		if current != expected {
			return Organization{}, ErrConflict
		}
		if err := checkOrganizationName(ctx, tx, actor, name, org); err != nil {
			return Organization{}, err
		}
		if _, err := tx.ExecContext(ctx, "UPDATE organizations SET name=? WHERE id=?", name, org); err != nil {
			return Organization{}, err
		}
	}
	return Organization{ID: org, Name: name, Role: "admin"}, tx.Commit()
}

func (s *Store) DeleteOrganization(ctx context.Context, actor, org string) error {
	return s.DeleteOrganizationAndNotify(ctx, actor, org, nil)
}

func (s *Store) DeleteOrganizationAndNotify(ctx context.Context, actor, org string, notify func(string)) error {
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
	rows, err := tx.QueryContext(ctx, `DELETE FROM organization_grants WHERE organization_id=?1
        OR workspace_id IN (SELECT id FROM workspaces WHERE organization_id=?1)
        RETURNING workspace_id`, org)
	if err != nil {
		return err
	}
	defer rows.Close()
	sources := map[string]bool{}
	for rows.Next() {
		var source string
		if err := rows.Scan(&source); err != nil {
			return err
		}
		sources[source] = true
	}
	if err := rows.Err(); err != nil {
		return err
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
	if err := tx.Commit(); err != nil {
		return err
	}
	if notify != nil {
		for source := range sources {
			notify(source)
		}
	}
	return nil
}

type OrganizationSpace struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Managed bool   `json:"managed"`
	Role    string `json:"role"`
}

// Report only the group's own grant, even if the administrator has a
// stronger role through a separate invitation. Never list blocked spaces.
func (s *Store) OrganizationSpaces(ctx context.Context, user, org string) ([]OrganizationSpace, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT w.id,coalesce(d.display_name,w.name),w.organization_id=?2,
		CASE WHEN w.organization_id=?2 AND a.workspace_id IS NULL THEN 'editor' ELSE coalesce(g.role,'') END
		FROM memberships m JOIN workspaces w
		LEFT JOIN organization_grants g ON g.workspace_id=w.id AND g.organization_id=?2
		LEFT JOIN workspace_access a ON a.workspace_id=w.id
		LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
		WHERE m.user_id=?1 AND m.organization_id=?2 AND m.role='admin'
		  AND (w.organization_id=?2 OR g.workspace_id IS NOT NULL)
		  AND coalesce(d.deleted,0)=0 AND NOT EXISTS(SELECT 1 FROM purged_workspaces WHERE id=w.id)
		  AND NOT EXISTS(SELECT 1 FROM organization_blocks b WHERE b.organization_id=w.organization_id AND b.user_id=?1)
		ORDER BY 2,w.id LIMIT ?3`, user, org, 2*MaxSpaces)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []OrganizationSpace{}
	for rows.Next() {
		var space OrganizationSpace
		if err := rows.Scan(&space.ID, &space.Name, &space.Managed, &space.Role); err != nil {
			return nil, err
		}
		items = append(items, space)
	}
	return items, rows.Err()
}
