package catalog

import (
	"context"
	"database/sql"
	"errors"
)

// Client request IDs must be UUIDs. This distinct key makes a retry after
// registration (including after a restart) resume the same default workspace.
const defaultRequest = "personal-default"

func (s *Store) PersonalWorkspace(ctx context.Context, user string, localOnly bool, published func(string) (bool, error)) (id string, seed bool, err error) {
	var org string
	err = s.db.QueryRowContext(ctx, `SELECT o.id FROM organizations o
        JOIN memberships m ON m.organization_id=o.id
        WHERE o.personal_for_user_id=? AND m.user_id=?`, user, user).Scan(&org)
	if err != nil {
		return "", false, err
	}
	id, seed, err = s.DefaultInOrganization(ctx, org, localOnly, published)
	if err != nil || id != "" {
		return id, seed, err
	}
	id, err = s.Register(ctx, user, Registration{OrganizationID: org, Name: "개인 작업공간", RequestID: defaultRequest})
	return id, !localOnly, err
}

// Also used by other admins of a personal organization. Resolving a default
// for display or deletion must never create one.
func (s *Store) DefaultInOrganization(ctx context.Context, org string, localOnly bool, published func(string) (bool, error)) (id string, seed bool, err error) {
	return defaultInOrganization(ctx, s.db, org, localOnly, published)
}

type queryer interface {
	QueryContext(context.Context, string, ...any) (*sql.Rows, error)
}

func defaultInOrganization(ctx context.Context, db queryer, org string, localOnly bool, published func(string) (bool, error)) (id string, seed bool, err error) {
	rows, err := db.QueryContext(ctx, `SELECT w.id,(w.registered_by=o.personal_for_user_id AND w.request_id=?) AS reserved
        FROM workspaces w JOIN organizations o ON o.id=w.organization_id
        LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
        WHERE w.organization_id=? AND o.personal_for_user_id IS NOT NULL AND coalesce(d.deleted,0)=0
        AND (NOT ? OR w.registered_by=o.personal_for_user_id)
        ORDER BY reserved DESC,w.rowid LIMIT ?`, defaultRequest, org, localOnly, MaxSpaces)
	if err != nil {
		return "", false, err
	}
	defer rows.Close()
	for rows.Next() {
		var reserved bool
		if err := rows.Scan(&id, &reserved); err != nil {
			return "", false, err
		}
		if localOnly {
			return id, false, nil
		}
		exists, err := published(id)
		if err != nil {
			return "", false, err
		}
		if exists || reserved {
			return id, !exists, nil
		}
		// An ordinary unpublished registration may contain edits on another Mac.
	}
	return "", false, rows.Err()
}

// The request ID binds these registrations without relying on mutable display names.
const starterPrefix = "starter-company/"

// StarterCompany may resume a pending seed, never recreate a removed starter.
func (s *Store) StarterCompany(ctx context.Context, user, personalID string) (string, error) {
	var id string
	err := s.db.QueryRowContext(ctx, `SELECT w.id FROM workspaces w
		JOIN memberships m ON m.organization_id=w.organization_id AND m.user_id=w.registered_by
		LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
		WHERE w.registered_by=? AND w.request_id=? AND m.role='admin' AND coalesce(d.deleted,0)=0`,
		user, starterPrefix+personalID).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return id, err
}
