package catalog

import "context"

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
	rows, err := s.db.QueryContext(ctx, `SELECT id,(registered_by=? AND request_id=?) AS reserved
        FROM workspaces WHERE organization_id=? AND (NOT ? OR registered_by=?)
        ORDER BY reserved DESC,rowid LIMIT ?`, user, defaultRequest, org, localOnly, user, MaxSpaces)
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
	if err := rows.Err(); err != nil {
		return "", false, err
	}
	id, err = s.Register(ctx, user, Registration{OrganizationID: org, Name: "나의 워크스페이스", RequestID: defaultRequest})
	return id, !localOnly, err
}
