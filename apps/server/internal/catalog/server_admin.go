package catalog

import (
	"context"
	"database/sql"
	"errors"
	"strings"
)

// BindServerAdmins runs before serving requests. A configured email identifies
// at most one Google account. Removing it from the configuration always denies
// access, and recycling an address never transfers the original binding.
func (s *Store) BindServerAdmins(ctx context.Context, emails map[string]bool) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for email := range emails {
		if err := bindServerAdmin(ctx, tx, email); err != nil {
			return err
		}
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	s.adminEmails = emails
	return nil
}

func bindServerAdmin(ctx context.Context, tx *sql.Tx, email string) error {
	_, err := tx.ExecContext(ctx, `INSERT INTO server_admin_identities(email,user_id)
        SELECT ?1,min(id) FROM users WHERE email=?1 COLLATE NOCASE AND email_verified=1 AND google_sub<>''
        HAVING count(*)=1 ON CONFLICT(email) DO NOTHING`, email)
	return err
}

type AdminAccounts struct {
	Accounts []string `json:"accounts"`
	Total    int      `json:"total"`
}

// Check the current, unambiguous login and read the directory from one snapshot.
// A server administrator has no extra workspace or organization capabilities.
func (s *Store) ServerAdmin(ctx context.Context, user string, list bool) (AdminAccounts, bool, error) {
	var accounts AdminAccounts
	if len(s.adminEmails) == 0 {
		return accounts, false, nil
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return accounts, false, err
	}
	defer tx.Rollback()
	var email string
	err = tx.QueryRowContext(ctx, `SELECT u.email FROM users u
        JOIN server_admin_identities a ON a.user_id=u.id AND a.email=u.email
        WHERE u.id=? AND u.google_sub<>'' AND u.email_verified=1
          AND NOT EXISTS (SELECT 1 FROM users other WHERE other.email=u.email COLLATE NOCASE
              AND other.email_verified=1 AND other.id<>u.id)`, user).Scan(&email)
	if errors.Is(err, sql.ErrNoRows) {
		return accounts, false, nil
	}
	if err != nil || !s.adminEmails[strings.ToLower(email)] {
		return accounts, false, err
	}
	if !list {
		return accounts, true, nil
	}
	rows, err := tx.QueryContext(ctx, `SELECT email,count(*) OVER() FROM users
        WHERE google_sub<>'' AND email_verified=1 AND email<>''
        ORDER BY email COLLATE NOCASE,id LIMIT 512`)
	if err != nil {
		return accounts, false, err
	}
	defer rows.Close()
	for rows.Next() {
		var address string
		if err := rows.Scan(&address, &accounts.Total); err != nil {
			return accounts, false, err
		}
		accounts.Accounts = append(accounts.Accounts, address)
	}
	return accounts, true, rows.Err()
}
