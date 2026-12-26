package catalog

import (
	"context"
	"database/sql"
)

type OrganizationMember struct {
	UserID string `json:"userID"`
	Email  string `json:"email"`
	Role   string `json:"role"`
}

func (s *Store) OrganizationMembers(ctx context.Context, actor, org string) ([]OrganizationMember, error) {
	return organizationMembers(ctx, s.db, actor, org)
}

func organizationMembers(ctx context.Context, db queryer, actor, org string) ([]OrganizationMember, error) {
	rows, err := db.QueryContext(ctx, `SELECT m.user_id,`+publicEmail+`,m.role
        FROM memberships m JOIN users u ON u.id=m.user_id
        WHERE m.organization_id=?1 AND EXISTS(
            SELECT 1 FROM memberships WHERE organization_id=?1 AND user_id=?2)
        ORDER BY m.role='admin' DESC,2 COLLATE NOCASE,1 LIMIT ?3`, org, actor, MaxMembers+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var members []OrganizationMember
	for rows.Next() {
		if len(members) >= MaxMembers {
			return nil, ErrLimit
		}
		var m OrganizationMember
		if err := rows.Scan(&m.UserID, &m.Email, &m.Role); err != nil {
			return nil, err
		}
		members = append(members, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(members) == 0 {
		return nil, sql.ErrNoRows
	}
	return members, nil
}

type MembershipChange struct {
	UserID     string
	Members    []OrganizationMember
	Workspaces map[string][]string // affected source IDs and their obsolete document aliases
}

// An addition takes a verified email. A removal takes a stable account ID.
func (s *Store) ChangeMembership(ctx context.Context, actor, org, email, removeID string) (MembershipChange, error) {
	var change MembershipChange
	if (email == "") == (removeID == "") {
		return change, ErrConflict
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return change, err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, actor == removeID); err != nil {
		return change, err
	}
	if removeID == "" {
		change.UserID, err = addMember(ctx, tx, org, email)
	} else {
		change.UserID = removeID
		err = removeMember(ctx, tx, org, removeID)
	}
	if err != nil {
		return change, err
	}
	change.Workspaces, err = replaceGrants(ctx, tx, org, change.UserID, removeID != "")
	if err != nil {
		return change, err
	}
	if actor != removeID {
		change.Members, err = organizationMembers(ctx, tx, actor, org)
		if err != nil {
			return change, err
		}
	}
	return change, tx.Commit()
}

func addMember(ctx context.Context, tx *sql.Tx, org, email string) (string, error) {
	user, err := recipient(ctx, tx, email)
	if err != nil {
		return "", err
	}
	var count int
	var duplicate bool
	err = tx.QueryRowContext(ctx, `SELECT count(*),count(*) FILTER(WHERE user_id=?)
        FROM memberships WHERE organization_id=?`, user, org).Scan(&count, &duplicate)
	if err != nil {
		return "", err
	}
	if duplicate {
		return "", ErrConflict
	}
	if count >= MaxMembers {
		return "", ErrLimit
	}
	if err := membershipCapacity(ctx, tx, user); err != nil {
		return "", err
	}
	_, err = tx.ExecContext(ctx, "INSERT INTO memberships(user_id,organization_id,role) VALUES(?,?,'member')", user, org)
	return user, err
}

func removeMember(ctx context.Context, tx *sql.Tx, org, user string) error {
	var role string
	err := tx.QueryRowContext(ctx, "SELECT role FROM memberships WHERE organization_id=? AND user_id=?", org, user).Scan(&role)
	if err != nil {
		return err
	}
	if role != "member" {
		return ErrReadOnly
	}
	_, err = tx.ExecContext(ctx, "DELETE FROM memberships WHERE organization_id=? AND user_id=?", org, user)
	return err
}

// Supersede direct grants even in the trash. Leaving an organization must not
// revive a previous invitation, including one to a single document.
func replaceGrants(ctx context.Context, tx *sql.Tx, org, user string, removing bool) (map[string][]string, error) {
	// At most one row per space without a grant plus this account's incoming grants.
	const limit = 2 * MaxSpaces
	rows, err := tx.QueryContext(ctx, `SELECT w.id,CASE WHEN g.document<>'' THEN g.id ELSE '' END
        FROM workspaces w LEFT JOIN grants g ON g.workspace_id=w.id AND g.user_id=?
        WHERE w.organization_id=? AND (? OR g.id IS NOT NULL) LIMIT ?`, user, org, removing, limit+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	spaces := make(map[string][]string)
	for count := 0; rows.Next(); count++ {
		if count >= limit {
			return nil, ErrLimit
		}
		var source, alias string
		if err := rows.Scan(&source, &alias); err != nil {
			return nil, err
		}
		aliases := spaces[source]
		if alias != "" {
			aliases = append(aliases, alias)
		}
		spaces[source] = aliases
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_, err = tx.ExecContext(ctx, `DELETE FROM grants WHERE user_id=? AND workspace_id IN
        (SELECT id FROM workspaces WHERE organization_id=?)`, user, org)
	return spaces, err
}
