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

// Only an invitation accepted by the recipient may add a membership.
func (s *Store) RemoveMember(ctx context.Context, actor, org, removeID string) (MembershipChange, error) {
	return s.removeMemberAccess(ctx, actor, org, removeID, false, "")
}

func (s *Store) CommitRemoval(ctx context.Context, actor, org, removeID string, block bool, revision string) (MembershipChange, error) {
	if revision == "" || actor == removeID {
		return MembershipChange{}, ErrReadOnly
	}
	return s.removeMemberAccess(ctx, actor, org, removeID, block, revision)
}

func (s *Store) removeMemberAccess(ctx context.Context, actor, org, removeID string, block bool, revision string) (MembershipChange, error) {
	change := MembershipChange{UserID: removeID}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return change, err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, actor == removeID); err != nil {
		return change, err
	}
	if revision != "" {
		review, err := removalReview(ctx, tx, actor, org, removeID, block)
		if err == sql.ErrNoRows || err == ErrReadOnly {
			return change, ErrConflict
		}
		if err != nil {
			return change, err
		}
		if review.Revision != revision {
			return change, ErrConflict
		}
	}
	if err := removeMember(ctx, tx, org, removeID); err != nil {
		return change, err
	}
	if block {
		if _, err := tx.ExecContext(ctx, "INSERT INTO organization_blocks VALUES(?,?)", org, removeID); err != nil {
			return change, err
		}
	}
	change.Workspaces, err = replaceGrants(ctx, tx, org, removeID, true)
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

func addMember(ctx context.Context, tx *sql.Tx, org, user string, role InvitationRole) error {
	var count int
	var duplicate bool
	err := tx.QueryRowContext(ctx, `SELECT count(*),count(*) FILTER(WHERE user_id=?)
        FROM memberships WHERE organization_id=?`, user, org).Scan(&count, &duplicate)
	if err != nil {
		return err
	}
	if duplicate {
		return ErrConflict
	}
	if count >= MaxMembers {
		return ErrLimit
	}
	if err := membershipCapacity(ctx, tx, user); err != nil {
		return err
	}
	// Rejoining takes both a fresh administrator invitation and recipient consent.
	if _, err := tx.ExecContext(ctx, "DELETE FROM organization_blocks WHERE organization_id=? AND user_id=?", org, user); err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, "INSERT INTO memberships(user_id,organization_id,role) VALUES(?,?,?)", user, org, role)
	return err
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

// Only legacy memberships supersede direct grants. Explicit grants remain
// independent. Wake polls for every workspace reached through this team.
func replaceGrants(ctx context.Context, tx *sql.Tx, org, user string, removing bool) (map[string][]string, error) {
	// At most one row per space without a grant plus this account's incoming grants.
	const limit = 3 * MaxSpaces
	rows, err := tx.QueryContext(ctx, `SELECT w.id,CASE WHEN g.document<>'' AND w.organization_id=?2 AND ((NOT ?3 AND a.workspace_id IS NULL) OR b.user_id IS NOT NULL) THEN g.id ELSE '' END
        FROM workspaces w LEFT JOIN grants g ON g.workspace_id=w.id AND g.user_id=?1
        LEFT JOIN workspace_access a ON a.workspace_id=w.id
        LEFT JOIN organization_blocks b ON b.user_id=?1 AND b.organization_id=w.organization_id
        WHERE ((w.organization_id=?2 AND (?3 OR g.id IS NOT NULL))
          OR EXISTS (SELECT 1 FROM organization_grants WHERE organization_id=?2 AND workspace_id=w.id))
          AND NOT EXISTS (SELECT 1 FROM purged_workspaces p WHERE p.id=w.id) LIMIT ?4`, user, org, removing, limit+1)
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
	_, err = tx.ExecContext(ctx, `DELETE FROM grants WHERE user_id=?1 AND workspace_id IN
        (SELECT id FROM workspaces WHERE organization_id=?2 AND ((NOT ?3 AND id NOT IN (SELECT workspace_id FROM workspace_access))
        OR EXISTS(SELECT 1 FROM organization_blocks WHERE organization_id=?2 AND user_id=?1)))`, user, org, removing)
	return spaces, err
}

// Changing a role never consumes grants. The administrator making the change
// remains in the organization, so even concurrent demotions preserve an admin.
func (s *Store) ChangeMemberRole(ctx context.Context, actor, org, target, expected, role string) (MembershipChange, error) {
	change := MembershipChange{UserID: target}
	if actor == target || !(expected == "member" && role == "admin" || expected == "admin" && role == "member") {
		return change, ErrReadOnly
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return change, err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return change, err
	}
	result, err := tx.ExecContext(ctx, "UPDATE memberships SET role=? WHERE organization_id=? AND user_id=? AND role=?", role, org, target, expected)
	if err != nil {
		return change, err
	}
	if count, err := result.RowsAffected(); err != nil {
		return change, err
	} else if count != 1 {
		return change, ErrConflict
	}
	if role == "member" {
		if _, err := tx.ExecContext(ctx, "DELETE FROM organization_invitations WHERE organization_id=? AND inviter_id=?", org, target); err != nil {
			return change, err
		}
	}
	change.Members, err = organizationMembers(ctx, tx, actor, org)
	if err != nil {
		return change, err
	}
	rows, err := tx.QueryContext(ctx, `SELECT id FROM workspaces w WHERE organization_id=?
        AND NOT EXISTS (SELECT 1 FROM purged_workspaces p WHERE p.id=w.id) LIMIT ?`, org, MaxSpaces+1)
	if err != nil {
		return change, err
	}
	defer rows.Close()
	change.Workspaces = make(map[string][]string)
	for rows.Next() {
		if len(change.Workspaces) >= MaxSpaces {
			return change, ErrLimit
		}
		var source string
		if err := rows.Scan(&source); err != nil {
			return change, err
		}
		change.Workspaces[source] = nil
	}
	if err := rows.Err(); err != nil {
		return change, err
	}
	return change, tx.Commit()
}
