// Package catalog stores identity and authorization separately from the event log.
package catalog

import (
	"context"
	"crypto/sha256"
	"database/sql"
	_ "embed"
	"errors"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/google/uuid"
	_ "modernc.org/sqlite"
)

//go:embed schema.sql
var schema string

//go:embed workspace_metadata.sql
var workspaceMetadata string

//go:embed sharing.sql
var sharing string

//go:embed organizations.sql
var organizations string

//go:embed agents.sql
var agentsSchema string

//go:embed invitations.sql
var invitationsSchema string

//go:embed invitation_message.sql
var invitationMessageSchema string

//go:embed access.sql
var accessSchema string

//go:embed invitation_role.sql
var invitationRoleSchema string

//go:embed workspace_invitations.sql
var workspaceInvitationsSchema string

type Store struct {
	db          *sql.DB
	adminEmails map[string]bool
}

func Open(root string) (*Store, error) {
	dir, err := filepath.Abs(filepath.Join(root, "v2"))
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	dsn := url.URL{Scheme: "file", Path: filepath.Join(dir, "catalog.sqlite"),
		RawQuery: "_txlock=immediate&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)"}
	db, err := sql.Open("sqlite", dsn.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	if err := migrate(db); err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db: db}, nil
}

func migrate(db *sql.DB) error {
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var version int
	if err = tx.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		return err
	}
	switch version {
	case 0:
		if _, err = tx.Exec(schema); err != nil {
			return err
		}
		fallthrough
	case 1:
		if _, err = tx.Exec(workspaceMetadata); err != nil {
			return err
		}
		fallthrough
	case 2:
		if _, err = tx.Exec(sharing); err != nil {
			return err
		}
		fallthrough
	case 3:
		if _, err = tx.Exec(organizations); err != nil {
			return err
		}
		fallthrough
	case 4:
		if _, err = tx.Exec(agentsSchema); err != nil {
			return err
		}
		fallthrough
	case 5:
		if _, err = tx.Exec(invitationsSchema); err != nil {
			return err
		}
		fallthrough
	case 6:
		if _, err = tx.Exec(invitationMessageSchema); err != nil {
			return err
		}
		fallthrough
	case 7:
		if _, err = tx.Exec(accessSchema); err != nil {
			return err
		}
		fallthrough
	case 8:
		if _, err = tx.Exec(invitationRoleSchema); err != nil {
			return err
		}
		fallthrough
	case 9:
		if _, err = tx.Exec(workspaceInvitationsSchema); err != nil {
			return err
		}
	case 10:
	default:
		return errors.New("unsupported catalog version")
	}
	if _, err = tx.Exec(managementSchema); err != nil {
		return err
	}
	if _, err = tx.Exec(publicRoutes); err != nil {
		return err
	}
	if _, err = tx.Exec(archiveSchema); err != nil {
		return err
	}
	if _, err = tx.Exec(documentViews + teamViews); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) Close() error { return s.db.Close() }

func newID() (string, error) {
	id, err := uuid.NewRandom()
	return strings.ToUpper(id.String()), err
}

type Profile struct {
	UserID                 string         `json:"userID"`
	Email                  string         `json:"email"`
	PersonalOrganizationID string         `json:"personalOrganizationID"`
	Organizations          []Organization `json:"organizations"`
}

type Organization struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Role string `json:"role"`
}

// Login accepts a verified Google subject and verified email (or an empty address).
// The reserved empty subject belongs to the local worktree and cannot be invited.
// One immediate transaction serializes first sign-ins and never restores a removed membership.
func (s *Store) Login(ctx context.Context, sub, email, token string, now, expires time.Time) (string, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	var id string
	err = tx.QueryRowContext(ctx, "SELECT id FROM users WHERE google_sub=?", sub).Scan(&id)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		id, err = createAccount(ctx, tx, sub, email)
	case err == nil:
		_, err = tx.ExecContext(ctx, "UPDATE users SET email=?,email_verified=? WHERE id=?", email, sub != "" && email != "", id)
	}
	if err != nil {
		return "", err
	}
	if err := bindWorkspaceInvitations(ctx, tx, id, now); err != nil {
		return "", err
	}
	// Bind pre-signup invitations once. Login itself never enrolls a member.
	if sub != "" && email != "" {
		if s.adminEmails[strings.ToLower(email)] {
			if err := bindServerAdmin(ctx, tx, email); err != nil {
				return "", err
			}
		}
		// A newly verified address may have been invited to an organization
		// this user already belongs to. Do not leave a second route back in.
		_, err = tx.ExecContext(ctx, `DELETE FROM organization_invitations WHERE email=?1 AND recipient_id IS NULL
            AND organization_id IN (SELECT organization_id FROM memberships WHERE user_id=?2)`, email, id)
		if err != nil {
			return "", err
		}
		_, err = tx.ExecContext(ctx, `UPDATE organization_invitations SET recipient_id=?
            WHERE email=? AND recipient_id IS NULL AND expires_at>?`, id, email, now.Unix())
		if err != nil {
			return "", err
		}
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM sessions WHERE expires_at<=? OR revoked_at IS NOT NULL", now.Unix()); err != nil {
		return "", err
	}
	digest := sha256.Sum256([]byte(token))
	if _, err = tx.ExecContext(ctx, "INSERT INTO sessions(token_digest,user_id,expires_at) VALUES(?,?,?)", digest[:], id, expires.Unix()); err != nil {
		return "", err
	}
	return id, tx.Commit()
}

func createAccount(ctx context.Context, tx *sql.Tx, sub, email string) (string, error) {
	user, err := newID()
	if err != nil {
		return "", err
	}
	org, err := newID()
	if err != nil {
		return "", err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO users(id,google_sub,email,email_verified) VALUES(?,?,?,?)", user, sub, email, sub != "" && email != ""); err != nil {
		return "", err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO organizations(id,name,personal_for_user_id) VALUES(?,'개인',?)", org, user); err != nil {
		return "", err
	}
	_, err = tx.ExecContext(ctx, "INSERT INTO memberships(user_id,organization_id,role) VALUES(?,?,'admin')", user, org)
	return user, err
}

func (s *Store) Authenticate(ctx context.Context, token string, now time.Time) (string, error) {
	digest := sha256.Sum256([]byte(token))
	var id string
	err := s.db.QueryRowContext(ctx, "SELECT user_id FROM sessions WHERE token_digest=? AND expires_at>? AND revoked_at IS NULL", digest[:], now.Unix()).Scan(&id)
	return id, err
}

func (s *Store) Logout(ctx context.Context, token string, now time.Time) error {
	digest := sha256.Sum256([]byte(token))
	_, err := s.db.ExecContext(ctx, "UPDATE sessions SET revoked_at=? WHERE token_digest=?", now.Unix(), digest[:])
	return err
}

func (s *Store) Profile(ctx context.Context, user string) (Profile, error) {
	p := Profile{UserID: user, Organizations: []Organization{}}
	if err := s.db.QueryRowContext(ctx, "SELECT email FROM users WHERE id=?", user).Scan(&p.Email); err != nil {
		return p, err
	}
	rows, err := s.db.QueryContext(ctx, `SELECT o.id,o.name,m.role,coalesce(o.personal_for_user_id=?1,0)
        FROM memberships m JOIN organizations o ON o.id=m.organization_id
        WHERE m.user_id=?1
        UNION ALL
        SELECT DISTINCT o.id,'공유받은 공간 · ' || coalesce(`+publicEmail+`,o.name),'guest',0
        FROM (SELECT workspace_id FROM grants WHERE user_id=?1 UNION SELECT workspace_id FROM workspace_paths WHERE user_id=?1) g JOIN workspaces w ON w.id=g.workspace_id
        JOIN organizations o ON o.id=w.organization_id
        LEFT JOIN users u ON u.id=o.personal_for_user_id
        LEFT JOIN workspace_metadata d ON d.workspace_id=w.id
        WHERE coalesce(d.deleted,0)=0
          AND NOT EXISTS(SELECT 1 FROM pending_access WHERE workspace_id=w.id)
          AND NOT EXISTS(SELECT 1 FROM memberships m WHERE m.user_id=?1 AND m.organization_id=o.id)
        ORDER BY 2,1`, user)
	if err != nil {
		return p, err
	}
	defer rows.Close()
	for rows.Next() {
		var o Organization
		var personal bool
		if err := rows.Scan(&o.ID, &o.Name, &o.Role, &personal); err != nil {
			return p, err
		}
		if personal {
			p.PersonalOrganizationID = o.ID
		}
		p.Organizations = append(p.Organizations, o)
	}
	return p, rows.Err()
}
