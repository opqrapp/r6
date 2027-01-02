package catalog

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

const MaxGrants = 128

// A migrated or unverified account may still have a valid session. Other
// people see a stable label until a verified address has been established.
const publicEmail = `CASE WHEN u.email_verified=1 AND u.email<>'' THEN u.email
    ELSE '사용자 ' || substr(u.id,1,8) END`

type Collaborator struct {
	UserID        string `json:"userID"`
	Email         string `json:"email"`
	Role          string `json:"role"`
	Inherited     bool   `json:"inherited"`
	WorkspaceRole string `json:"workspaceRole,omitempty"`
}

// A document roster includes the people who can open its parent. The scope
// identifies the membership or invitation that currently grants access.
const rosterPaths = `WITH paths(user_id,role,inherited,scope) AS (
        SELECT user_id,role,(internal OR ?2<>''),scope
        FROM workspace_paths WHERE workspace_id=?1
        UNION ALL
        SELECT user_id,role,0,'grant:'||id FROM grants
        WHERE workspace_id=?1 AND document=?2 AND document<>''
    ), `

const rankPaths = ` ranked AS (
        SELECT *,row_number() OVER(PARTITION BY user_id
           ORDER BY role='owner' DESC,role='editor' DESC,inherited DESC,scope) AS priority
        FROM visible
    ), roster AS (SELECT * FROM ranked WHERE priority=1) `

const collaboratorRoster = rosterPaths + `visible AS (SELECT * FROM paths),` + rankPaths

const ownRoster = rosterPaths + `visible AS (SELECT * FROM paths WHERE user_id=?4),` + rankPaths

// Filter before ranking: even the stronger role on an already known direct
// recipient could otherwise disclose that they belong to a private team.
const visibleRoster = rosterPaths + `visible AS (
    SELECT * FROM paths p WHERE p.user_id=?4 OR p.role='owner' OR p.scope LIKE 'grant:%'
        OR EXISTS (SELECT 1 FROM memberships m WHERE m.user_id=?4
            AND p.scope IN ('org:'||m.organization_id,'team:'||?1||':'||m.organization_id))
),` + rankPaths

type rosterView uint8

const (
	allCollaborators rosterView = iota
	visibleCollaborators
	ownWorkspaceAccess
	manageDocumentAccess
)

func (s *Store) VisibleCollaborators(ctx context.Context, source, document, viewer string) ([]Collaborator, error) {
	return s.collaborators(ctx, source, document, viewer, visibleCollaborators)
}

// The management roster shows the grant being changed even if a broader
// grant wins. Comment, presence and authorization paths use effective roles.
func (s *Store) SharingCollaborators(ctx context.Context, ws Workspace, document, viewer string) ([]Collaborator, error) {
	view := visibleCollaborators
	if !ws.CanManage && document == "" {
		view = ownWorkspaceAccess
	} else if ws.CanManage && document != "" {
		view = manageDocumentAccess
	}
	return s.collaborators(ctx, ws.SourceID, document, viewer, view)
}

// Collaborators uses an authorized source workspace, never a client-supplied organization.
func (s *Store) Collaborators(ctx context.Context, source, document string) ([]Collaborator, error) {
	return s.collaborators(ctx, source, document, "", allCollaborators)
}

func (s *Store) collaborators(ctx context.Context, source, document, viewer string, view rosterView) ([]Collaborator, error) {
	const maxRoster = MaxMembers*(MaxOrganizations+1) + MaxGrants
	query := collaboratorRoster
	args := []any{source, document, maxRoster + 1}
	fields := "r.role,r.inherited,''"
	if view != allCollaborators {
		query = visibleRoster
		if view == ownWorkspaceAccess {
			query = ownRoster
		}
		args = append(args, viewer)
		fields = "r.role,r.inherited OR r.scope LIKE 'team:%',''"
	}
	if view == manageDocumentAccess {
		query += `, direct AS (SELECT user_id,role FROM visible WHERE NOT inherited),
            parent AS (SELECT user_id,CASE WHEN max(role='editor') THEN 'editor' ELSE 'viewer' END role
                FROM visible WHERE inherited GROUP BY user_id) `
		fields = `coalesce(d.role,r.role),d.role IS NULL,CASE WHEN d.role IS NOT NULL THEN coalesce(p.role,'') ELSE '' END`
	}
	query += "SELECT u.id," + publicEmail + "," + fields + " FROM roster r JOIN users u ON u.id=r.user_id "
	if view == manageDocumentAccess {
		query += "LEFT JOIN direct d ON d.user_id=r.user_id AND r.role<>'owner' LEFT JOIN parent p ON p.user_id=r.user_id "
	}
	rows, err := s.db.QueryContext(ctx, query+`ORDER BY r.role='owner' DESC,4 DESC,2,1 LIMIT ?3`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var collaborators []Collaborator
	for rows.Next() {
		var m Collaborator
		if err := rows.Scan(&m.UserID, &m.Email, &m.Role, &m.Inherited, &m.WorkspaceRole); err != nil {
			return nil, err
		}
		if len(collaborators) >= maxRoster {
			return nil, ErrLimit
		}
		collaborators = append(collaborators, m)
	}
	return collaborators, rows.Err()
}

// The returned IDs are obsolete document projections. Removing a grant from
// the catalog revokes its access even if the process stops before collection.
type GrantChange struct {
	UserID  string
	Changed bool
	Removed []string
}

// The public ID selects precisely the grant being surrendered. An old
// document window cannot surrender a later invitation to the same document.
func (s *Store) LeaveShare(ctx context.Context, user, workspace string) (GrantChange, error) {
	change := GrantChange{UserID: user}
	var document string
	err := s.db.QueryRowContext(ctx, `DELETE FROM grants WHERE user_id=?1 AND
        ((document='' AND workspace_id=?2) OR (document<>'' AND id=?2)) RETURNING document`,
		user, workspace).Scan(&document)
	change.Changed = err == nil
	if change.Changed && document != "" {
		change.Removed = []string{workspace}
	}
	return change, err
}

// ChangeGrant resolves addresses once. All subsequent checks use the account ID.
// It creates a private document snapshot before publishing that grant.
func (s *Store) ChangeGrant(ctx context.Context, actor, source, document string, member Collaborator,
	snapshot func(string) error) (GrantChange, error) {
	var change GrantChange
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return change, err
	}
	defer tx.Rollback()
	var org string
	var explicit bool
	err = tx.QueryRowContext(ctx, `SELECT w.organization_id,EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=w.id)
        FROM workspaces w
        JOIN memberships m ON m.organization_id=w.organization_id
        LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
        WHERE w.id=? AND m.user_id=? AND m.role='admin' AND coalesce(d.deleted,0)=0`, source, actor).Scan(&org, &explicit)
	if err != nil {
		return change, err
	}
	if member.Role != "" {
		id, err := recipient(ctx, tx, member.Email)
		if err != nil {
			return change, err
		}
		if member.UserID != "" {
			// A role change from an old roster must not re-invite someone
			// who has left or been removed in the meantime.
			var existing bool
			err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM grants
                WHERE workspace_id=? AND document=? AND user_id=?)`, source, document, id).Scan(&existing)
			if err != nil {
				return change, err
			}
			if member.UserID != id || !existing {
				return change, ErrConflict
			}
		}
		member.UserID = id
	}
	change.UserID = member.UserID
	var inOrganization bool
	err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM memberships
        WHERE organization_id=? AND user_id=? AND (role='admin'
            OR NOT EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=?)))`, org, member.UserID, source).Scan(&inOrganization)
	if err != nil {
		return change, err
	}
	if inOrganization {
		return change, ErrConflict
	}
	if document != "" && !explicit {
		var inherited bool
		err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM grants WHERE workspace_id=? AND user_id=? AND document='')`, source, member.UserID).Scan(&inherited)
		if err != nil {
			return change, err
		}
		if inherited {
			return change, ErrConflict
		}
	}
	if member.Role == "" {
		err = change.removeGrants(ctx, tx, source, document, false)
	} else {
		if document == "" && !explicit {
			// Only legacy workspace grants supersede direct document streams.
			err = change.removeGrants(ctx, tx, source, document, true)
		}
		if err == nil {
			err = change.putGrant(ctx, tx, source, document, member.Role, snapshot)
		}
	}
	if err != nil {
		return change, err
	}
	return change, tx.Commit()
}

func recipient(ctx context.Context, tx *sql.Tx, email string) (string, error) {
	var id string
	var count int
	err := tx.QueryRowContext(ctx, `SELECT coalesce(min(id),''),count(*) FROM (
        SELECT id FROM users WHERE email_verified=1 AND email=? COLLATE NOCASE LIMIT 2)`, email).Scan(&id, &count)
	if err != nil {
		return "", err
	}
	switch count {
	case 0:
		return "", sql.ErrNoRows
	case 1:
		return id, nil
	default:
		return "", ErrConflict
	}
}

func (change *GrantChange) putGrant(ctx context.Context, tx *sql.Tx, source, document, role string,
	snapshot func(string) error) error {
	var blocked bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM organization_blocks b JOIN workspaces w ON w.organization_id=b.organization_id
        WHERE w.id=?1 AND b.user_id=?2)
        OR (?3='' AND EXISTS(SELECT 1 FROM workspace_invitations
            WHERE workspace_id=?1 AND recipient_id=?2 AND expires_at>?4))`,
		source, change.UserID, document, time.Now().Unix()).Scan(&blocked)
	if err != nil {
		return err
	}
	if blocked {
		return ErrConflict
	}
	var id, previous string
	err = tx.QueryRowContext(ctx, `SELECT id,role FROM grants WHERE workspace_id=? AND user_id=? AND document=?`, source, change.UserID, document).Scan(&id, &previous)
	if err == nil {
		if previous == role {
			return nil
		}
		change.Changed = true
		_, err = tx.ExecContext(ctx, "UPDATE grants SET role=? WHERE id=?", role, id)
		return err
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	var outgoing, incoming int
	err = tx.QueryRowContext(ctx, `SELECT (SELECT count(*) FROM grants WHERE workspace_id=?),
        (SELECT count(*) FROM grants WHERE user_id=?)`, source, change.UserID).Scan(&outgoing, &incoming)
	if err != nil {
		return err
	}
	if outgoing >= MaxGrants || incoming >= MaxSpaces {
		return ErrLimit
	}
	id, err = newID()
	if err != nil {
		return err
	}
	change.Changed = true
	_, err = tx.ExecContext(ctx, "INSERT INTO grants(id,workspace_id,document,user_id,role) VALUES(?,?,?,?,?)",
		id, source, document, change.UserID, role)
	if err != nil || document == "" {
		return err
	}
	return snapshot(id)
}

func (change *GrantChange) removeGrants(ctx context.Context, tx *sql.Tx, source, document string, replacing bool) error {
	rows, err := tx.QueryContext(ctx, `DELETE FROM grants WHERE workspace_id=? AND user_id=? AND
        CASE WHEN ? THEN document<>'' ELSE document=? END RETURNING id,document`, source, change.UserID, replacing, document)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id, doc string
		if err := rows.Scan(&id, &doc); err != nil {
			return err
		}
		change.Changed = true
		if doc != "" {
			change.Removed = append(change.Removed, id)
		}
	}
	return rows.Err()
}
