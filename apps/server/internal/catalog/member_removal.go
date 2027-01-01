package catalog

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"fmt"
)

type RemovalSpace struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Archived bool   `json:"archived"`
	Before   string `json:"before"`
	After    string `json:"after"`
	Direct   string `json:"direct"`
	Editors  int    `json:"editors"`
	Viewers  int    `json:"viewers"`
}

type RemovalReview struct {
	Revision string             `json:"revision"`
	Member   OrganizationMember `json:"member"`
	Spaces   []RemovalSpace     `json:"spaces"`
}

func (s *Store) ReviewRemoval(ctx context.Context, actor, org, target string, block bool) (RemovalReview, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return RemovalReview{}, err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return RemovalReview{}, err
	}
	return removalReview(ctx, tx, actor, org, target, block)
}

// Hash every route, even when masked by a stronger grant. Names of other
// teams and individual document identifiers never leave the catalog.
func removalReview(ctx context.Context, tx *sql.Tx, actor, org, target string, block bool) (RemovalReview, error) {
	out := RemovalReview{Spaces: []RemovalSpace{}}
	var identity string
	err := tx.QueryRowContext(ctx, `SELECT m.user_id,`+publicEmail+`,m.role,json_array(o.name,m.rowid)
        FROM memberships m JOIN users u ON u.id=m.user_id JOIN organizations o ON o.id=m.organization_id
        WHERE m.organization_id=? AND m.user_id=?`, org, target).Scan(&out.Member.UserID, &out.Member.Email, &out.Member.Role, &identity)
	if err != nil {
		return out, err
	}
	if actor == target || out.Member.Role != "member" {
		return out, ErrReadOnly
	}
	digest := sha256.New()
	fmt.Fprintf(digest, "%q %q %q %q %q %t\n", actor, org, target, identity, out.Member.Email, block)
	rows, err := tx.QueryContext(ctx, `WITH paths AS (
      SELECT workspace_id,scope,role,scope NOT IN ('org:'||?2,'team:'||workspace_id||':'||?2) AS survives
      FROM workspace_paths WHERE user_id=?1
    ), access AS (
      SELECT workspace_id,max(CASE role WHEN 'editor' THEN 2 ELSE 1 END) AS before_rank,
          max(CASE WHEN survives THEN CASE role WHEN 'editor' THEN 2 ELSE 1 END ELSE 0 END) AS after_rank,
          json_group_array(json_array(scope,role) ORDER BY scope) AS routes FROM paths GROUP BY workspace_id
    ), direct AS (
      SELECT workspace_id,max(CASE WHEN document='' THEN role ELSE '' END) AS role,
          count(*) FILTER(WHERE document<>'' AND role='editor') AS editors,
          count(*) FILTER(WHERE document<>'' AND role='viewer') AS viewers,
          json_group_array(json_array(id,document,role) ORDER BY id) AS snapshot
      FROM grants WHERE user_id=?1 GROUP BY workspace_id
    )
    SELECT w.id,coalesce(d.display_name,w.name),coalesce(d.deleted,0),w.organization_id=?2,
        coalesce(d.revision,0),coalesce(a.routes,''),coalesce(g.snapshot,''),
        CASE a.before_rank WHEN 2 THEN 'editor' WHEN 1 THEN 'viewer' ELSE '' END,
        CASE a.after_rank WHEN 2 THEN 'editor' WHEN 1 THEN 'viewer' ELSE '' END,
        coalesce(g.role,''),coalesce(g.editors,0),coalesce(g.viewers,0)
    FROM workspaces w LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
      LEFT JOIN access a ON a.workspace_id=w.id LEFT JOIN direct g ON g.workspace_id=w.id
    WHERE (w.organization_id=?2 OR EXISTS(SELECT 1 FROM organization_grants WHERE organization_id=?2 AND workspace_id=w.id))
      AND NOT EXISTS(SELECT 1 FROM purged_workspaces WHERE id=w.id)
    ORDER BY w.id LIMIT ?3`, target, org, 3*MaxSpaces+1)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	for i := 0; rows.Next(); i++ {
		if i >= 3*MaxSpaces {
			return out, ErrLimit
		}
		var item RemovalSpace
		var managed bool
		var revision int64
		var paths, grants string
		if err := rows.Scan(&item.ID, &item.Name, &item.Archived, &managed, &revision, &paths, &grants, &item.Before, &item.After, &item.Direct, &item.Editors, &item.Viewers); err != nil {
			return out, err
		}
		fmt.Fprintf(digest, "%q %q %t %t %d %q %q\n", item.ID, item.Name, managed, item.Archived, revision, paths, grants)
		if !managed {
			continue
		}
		if block {
			item.After = ""
		}
		out.Spaces = append(out.Spaces, item)
	}
	if err := rows.Err(); err != nil {
		return out, err
	}
	out.Revision = fmt.Sprintf("%x", digest.Sum(nil))
	return out, nil
}
