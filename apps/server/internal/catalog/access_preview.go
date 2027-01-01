package catalog

import (
	"cmp"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json/v2"
	"slices"
)

type AccessEffect struct {
	GrantID string `json:"grantID,omitempty"`
	Email   string `json:"email"`
	Before  string `json:"before"`
	After   string `json:"after"`
}

// Keep the path, even where a stronger grant masks its effect. Never send
// the underlying identifiers or a hidden team's intersection to the client.
type accessPerson struct {
	GrantID string `json:"-"`
	Email   string
	Role    string
	Paths   string
}

type accessAudience struct {
	Hidden bool
	People map[string]accessPerson
}

func readAudience(ctx context.Context, tx *sql.Tx, source, actor string) (accessAudience, error) {
	const maxPeople = (MaxOrganizations+1)*MaxMembers + MaxGrants
	out := accessAudience{People: make(map[string]accessPerson)}
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM organization_grants g
        WHERE g.workspace_id=? AND NOT EXISTS (SELECT 1 FROM memberships m
        WHERE m.organization_id=g.organization_id AND m.user_id=?))`, source, actor).Scan(&out.Hidden)
	if err != nil {
		return out, err
	}

	// New direct grants receive random IDs in each transaction. A stable
	// scope lets the exact same preview be verified again at commit.
	rows, err := tx.QueryContext(ctx, `WITH routes AS (
        SELECT p.user_id,p.role,b.user_id IS NOT NULL AS blocked,
            CASE WHEN p.scope LIKE 'grant:%' THEN substr(p.scope,7) ELSE '' END AS grant_id,
            CASE WHEN p.scope LIKE 'grant:%' THEN 'direct'
                 WHEN p.scope LIKE 'org:%' THEN 'team:'||w.id||':'||w.organization_id
                 ELSE p.scope END AS route
        FROM unblocked_paths p JOIN workspaces w ON w.id=p.workspace_id
        LEFT JOIN organization_blocks b ON b.organization_id=w.organization_id AND b.user_id=p.user_id
        WHERE w.id=?1
    ) SELECT u.id,`+publicEmail+`,max(grant_id),
        CASE WHEN max(blocked) THEN '' WHEN max(role='owner') THEN 'owner'
             WHEN max(role='editor') THEN 'editor' ELSE 'viewer' END,
        json_group_array(json_array(route,role) ORDER BY route,role)
        FROM routes p JOIN users u ON u.id=p.user_id
        GROUP BY p.user_id LIMIT ?2`, source, maxPeople+1)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		var person accessPerson
		if err := rows.Scan(&id, &person.Email, &person.GrantID, &person.Role, &person.Paths); err != nil {
			return out, err
		}
		if len(out.People) >= maxPeople {
			return out, ErrLimit
		}
		out.People[id] = person
	}
	return out, rows.Err()
}

func (a accessAudience) effects(next accessAudience) []AccessEffect {
	if a.Hidden || next.Hidden {
		return nil
	}
	result := []AccessEffect{}
	for id, old := range a.People {
		now := next.People[id]
		if old.Role != "owner" && now.Role != "owner" && old.Paths != now.Paths {
			result = append(result, AccessEffect{GrantID: old.GrantID, Email: old.Email, Before: old.Role, After: now.Role})
		}
	}
	for id, now := range next.People {
		if _, ok := a.People[id]; !ok && now.Role != "owner" {
			result = append(result, AccessEffect{Email: now.Email, After: now.Role})
		}
	}
	if len(result) > 2*MaxMembers {
		return nil
	}
	slices.SortFunc(result, func(a, b AccessEffect) int { return cmp.Compare(a.Email, b.Email) })
	return result
}

func previewAccess(ctx context.Context, tx *sql.Tx, actor, source string, previous *WorkspaceAccess, before accessAudience, next WorkspaceAccess) error {
	after, err := readAudience(ctx, tx, source, actor)
	if err != nil {
		return err
	}
	// New grants have different random IDs at preview and commit. The
	// audience already binds each route to its resolved account.
	entries := slices.Clone(next.Access)
	for i := range entries {
		entries[i].GrantID = ""
	}
	body, err := json.Marshal([]any{actor, source, previous.Revision, entries, before, after}, json.Deterministic(true))
	if err != nil {
		return err
	}
	digest := sha256.Sum256(body)
	previous.Preview = hex.EncodeToString(digest[:])
	previous.Effects = before.effects(after)
	return nil
}
