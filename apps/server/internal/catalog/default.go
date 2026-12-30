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
	if err == nil && localOnly && id != "" {
		err = s.completeLocalStarter(ctx, user, id)
	}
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

func registerStarterCompany(ctx context.Context, tx *sql.Tx, user, personalID string) error {
	const name = "내 회사"
	// Even an ordinary member may already belong to a company with this name.
	var member bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM memberships m
		JOIN organizations o ON o.id=m.organization_id
		WHERE m.user_id=? AND m.role='member' AND o.name=?)`, user, name).Scan(&member)
	if err != nil || member {
		return err
	}
	org, err := createOrganization(ctx, tx, user, name)
	if errors.Is(err, ErrConflict) || errors.Is(err, ErrLimit) {
		return nil
	}
	if err != nil {
		return err
	}
	_, err = insertWorkspace(ctx, tx, user, Registration{
		OrganizationID: org.ID, Name: "회사 작업공간", RequestID: starterPrefix + personalID,
	})
	return err
}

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

// One local development build registered only the new personal starter.
// Check the original registration and its full history in the same immediate
// transaction as creation. Even a trashed workspace rules out this repair.
func (s *Store) completeLocalStarter(ctx context.Context, user, id string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var incomplete bool
	err = tx.QueryRowContext(ctx, `SELECT EXISTS(
		SELECT 1 FROM workspaces w
		JOIN organizations o ON o.id=w.organization_id AND o.personal_for_user_id=?1
		JOIN memberships m ON m.organization_id=o.id AND m.user_id=?1 AND m.role='admin'
		WHERE w.registered_by=?1 AND w.id=?2 AND w.request_id=?3 AND w.name='개인 작업공간'
		AND NOT EXISTS(SELECT 1 FROM workspace_metadata WHERE workspace_id=?2)
		AND NOT EXISTS(SELECT 1 FROM workspaces WHERE registered_by=?1 AND id<>?2)
		AND NOT EXISTS(SELECT 1 FROM memberships WHERE user_id=?1 AND organization_id<>o.id)
	)`, user, id, defaultRequest).Scan(&incomplete)
	if err != nil || !incomplete {
		return err
	}
	if err := registerStarterCompany(ctx, tx, user, id); err != nil {
		return err
	}
	return tx.Commit()
}
