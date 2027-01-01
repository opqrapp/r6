package catalog

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json/v2"
)

type WebVersions func(string) (string, int, int, error)

type ManagementReview struct {
	Name        string `json:"name"`
	From        string `json:"sourceName"`
	To          string `json:"destinationName"`
	SenderAfter string `json:"senderAfter"`
	Former      Roles  `json:"former"`
	Incoming    Roles  `json:"incoming"`
	Teams       int    `json:"teams"`
	TeamEditors int    `json:"teamEditors"`
	People      int    `json:"people"`
	Editors     int    `json:"editors"`
	Documents   int    `json:"documents"`
	Web         int    `json:"web"`
	Private     int    `json:"privateCount"`
	Preview     string `json:"preview"`
}
type Roles struct {
	Admin    int `json:"admin"`
	Editor   int `json:"editor"`
	Viewer   int `json:"viewer"`
	Document int `json:"document"`
	None     int `json:"none"`
}

func (r *Roles) add(role string) {
	switch role {
	case "owner":
		r.Admin++
	case "editor":
		r.Editor++
	case "viewer":
		r.Viewer++
	case "document":
		r.Document++
	default:
		r.None++
	}
}

// Only aggregate administrator outcomes leave the catalog. Never expose an
// outside organization's roster, or grant addresses, to a prospective owner.
func managementReview(ctx context.Context, tx *sql.Tx, space, source, dest, sender string, access WorkspaceAccess, web WebVersions) (ManagementReview, error) {
	var out ManagementReview
	var revision int64
	err := tx.QueryRowContext(ctx, `SELECT coalesce(m.display_name,w.name),coalesce(m.revision,0),a.name,b.name,
 (SELECT count(*) FROM grants WHERE workspace_id=w.id AND document<>'')
 FROM workspaces w JOIN organizations a ON a.id=w.organization_id JOIN organizations b ON b.id=?2
 LEFT JOIN workspace_metadata m ON m.workspace_id=w.id WHERE w.id=?1`, space, dest).Scan(&out.Name, &revision, &out.From, &out.To, &out.Documents)
	if err != nil {
		return out, err
	}
	for _, g := range access.Access {
		if g.OrganizationID != "" {
			out.Teams++
			if g.Role == "editor" {
				out.TeamEditors++
			}
		} else {
			out.People++
			if g.Role == "editor" {
				out.Editors++
			}
		}
	}
	// Non-owner paths survive. For legacy teams, transferManagement freezes
	// the old implicit editor grant, including for former administrators.
	rows, err := tx.QueryContext(ctx, `WITH admins AS (
 SELECT user_id,max(organization_id=?2) AS old,max(organization_id=?3) AS next
 FROM memberships WHERE organization_id IN (?2,?3) AND role='admin' GROUP BY user_id
 ) SELECT a.user_id,a.old,a.next,CASE
 WHEN max(p.role='editor') OR (a.old AND EXISTS(SELECT 1 FROM organizations o WHERE o.id=?2 AND o.personal_for_user_id IS NULL)
 AND NOT EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=?1)) THEN 'editor'
 WHEN max(p.role='viewer') THEN 'viewer'
 WHEN EXISTS(SELECT 1 FROM grants g WHERE g.workspace_id=?1 AND g.user_id=a.user_id AND g.document<>'') THEN 'document'
 ELSE 'none' END
 FROM admins a LEFT JOIN workspace_paths p ON p.workspace_id=?1 AND p.user_id=a.user_id
 GROUP BY a.user_id ORDER BY a.user_id`, space, source, dest)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	var admins []string
	for rows.Next() {
		var user, role string
		var old, next bool
		if err = rows.Scan(&user, &old, &next, &role); err != nil {
			return out, err
		}
		if next {
			before := role
			if old {
				before = "owner"
			}
			out.Incoming.add(before)
			role = "owner"
			admins = append(admins, user)
		}
		if old {
			out.Former.add(role)
		}
		if user == sender {
			out.SenderAfter = role
		}
	}
	if err = rows.Err(); err != nil {
		return out, err
	}
	versions, count, private, err := web(space)
	if err != nil {
		return out, err
	}
	out.Web = count
	out.Private = private
	data, err := json.Marshal([]any{space, source, dest, sender, access.Revision, revision, admins, versions, out})
	if err != nil {
		return out, err
	}
	digest := sha256.Sum256(data)
	out.Preview = hex.EncodeToString(digest[:])
	return out, nil
}
