package catalog

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
)

// The first half of a web link locates its database without exposing a workspace ID.
// Trashing permanently retires that prefix, including through older server builds.
const publicRoutes = `
CREATE TABLE IF NOT EXISTS public_routes (
    workspace TEXT PRIMARY KEY REFERENCES workspaces(id),
    prefix TEXT NOT NULL UNIQUE CHECK(length(prefix)=32)
) STRICT;
CREATE TRIGGER IF NOT EXISTS trash_public_route AFTER INSERT ON workspace_metadata
WHEN NEW.deleted=1 BEGIN
    DELETE FROM public_routes WHERE workspace=NEW.workspace_id;
END;
CREATE TRIGGER IF NOT EXISTS remove_public_route AFTER UPDATE OF deleted ON workspace_metadata
WHEN NEW.deleted=1 BEGIN
    DELETE FROM public_routes WHERE workspace=NEW.workspace_id;
END;`

func (s *Store) PublicRoute(ctx context.Context, workspace string, create bool) (string, error) {
	if create {
		var key [16]byte
		rand.Read(key[:])
		if _, err := s.db.ExecContext(ctx, `INSERT INTO public_routes(workspace,prefix)
            VALUES(?,?) ON CONFLICT(workspace) DO NOTHING`, workspace, hex.EncodeToString(key[:])); err != nil {
			return "", err
		}
	}
	var prefix string
	err := s.db.QueryRowContext(ctx, "SELECT prefix FROM public_routes WHERE workspace=?", workspace).Scan(&prefix)
	if !create && errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return prefix, err
}

func (s *Store) PublicWorkspace(ctx context.Context, prefix string) (string, error) {
	var workspace string
	err := s.db.QueryRowContext(ctx, `SELECT p.workspace FROM public_routes p
        LEFT JOIN workspace_metadata m ON m.workspace_id=p.workspace
        WHERE p.prefix=? AND coalesce(m.deleted,0)=0`, prefix).Scan(&workspace)
	return workspace, err
}

// A saved personal document is visible only to its author in their own organization.
func (s *Store) CheckPersonalOrganization(ctx context.Context, user, org string) error {
	var one int
	return s.db.QueryRowContext(ctx, `SELECT 1 FROM organizations
        WHERE id=? AND personal_for_user_id=?`, org, user).Scan(&one)
}
