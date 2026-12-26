package catalog

import "context"

const MaxMembers = 1024

type Member struct {
	UserID string `json:"userID"`
	Email  string `json:"email"`
}

func (s *Store) WorkspaceMembers(ctx context.Context, user, workspace string) ([]Member, error) {
	ws, err := s.Workspace(ctx, user, workspace)
	if err != nil {
		return nil, err
	}
	return s.members(ctx, ws.OrganizationID)
}

func (s *Store) TeamMembers(ctx context.Context, user, team string) ([]Member, error) {
	if _, err := s.PreviewTeam(ctx, team, user); err != nil {
		return nil, err
	}
	return s.members(ctx, team)
}

// No Google subject, other membership or session data leaves the catalog.
func (s *Store) members(ctx context.Context, org string) ([]Member, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT u.id,u.email FROM memberships m
		JOIN users u ON u.id=m.user_id WHERE m.organization_id=?
		ORDER BY u.email COLLATE NOCASE,u.id LIMIT ?`, org, MaxMembers+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var members []Member
	for rows.Next() {
		var m Member
		if err := rows.Scan(&m.UserID, &m.Email); err != nil {
			return nil, err
		}
		members = append(members, m)
	}
	return members, rows.Err()
}
