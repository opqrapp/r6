package privatetabs

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"time"
)

const (
	lease      = 30 * time.Second
	maxDevices = 32
)

type Views struct {
	ClientID string   `json:"clientID"`
	Open     []string `json:"open"`
	Folder   *Folder  `json:"folder,omitzero"`
}

type Header struct {
	ID         string `json:"id"`
	Revision   int64  `json:"revision"`
	OtherOpen  bool   `json:"otherOpen"`
	Sealed     bool   `json:"sealed"`
	SealedByMe bool   `json:"sealedByMe"`
}

type Index struct {
	PrivateAssets bool     `json:"privateAssets,omitzero"`
	Tabs          []Header `json:"tabs"`
	Folder        *Folder  `json:"folder,omitzero"`
}

func ensureLeasePrecision(ctx context.Context, tx *sql.Tx) error {
	var precise bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM pragma_table_info('private_tab_views')
		WHERE name='expires_nanos')`).Scan(&precise)
	if err != nil || precise {
		return err
	}
	// Older servers dropped the fractional second. Protect those views through that second.
	_, err = tx.ExecContext(ctx, "ALTER TABLE private_tab_views ADD COLUMN expires_nanos INTEGER NOT NULL DEFAULT 999999999")
	return err
}

func (scope Scope) open(ctx context.Context, tx *sql.Tx, client string, ids []string, now time.Time, replace bool) error {
	if _, err := tx.ExecContext(ctx, `DELETE FROM private_tab_views WHERE workspace=? AND author=?
		AND ((expires,expires_nanos)<=(?,?) OR (? AND client=?))`,
		scope.Workspace, scope.Author, now.Unix(), now.Nanosecond(), replace, client); err != nil {
		return err
	}
	if len(ids) == 0 {
		return nil
	}
	var devices int
	if err := tx.QueryRowContext(ctx, `SELECT count(DISTINCT client) FROM private_tab_views WHERE workspace=? AND author=? AND client<>?`,
		scope.Workspace, scope.Author, client).Scan(&devices); err != nil {
		return err
	}
	if devices >= maxDevices {
		return ErrFull
	}
	data, err := json.Marshal(ids)
	if err != nil {
		return err
	}
	expires := now.Add(lease)
	_, err = tx.ExecContext(ctx, `INSERT OR REPLACE INTO private_tab_views(workspace,author,id,client,expires,expires_nanos)
		SELECT workspace,author,id,?,?,? FROM private_tabs
		WHERE workspace=? AND author=? AND data IS NOT NULL AND id IN (SELECT value FROM json_each(?))`,
		client, expires.Unix(), expires.Nanosecond(), scope.Workspace, scope.Author, string(data))
	return err
}

// Refresh the device's editing tabs and inspect the others in the same
// transaction that excludes concurrent close requests.
func (scope Scope) List(ctx context.Context, db *sql.DB, views Views, now time.Time) (Index, error) {
	var result Index
	if ok, err := exists(ctx, db); err != nil || (!ok && views.Folder == nil) {
		return result, err
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return result, err
	}
	defer tx.Rollback()
	if views.Folder != nil {
		if err = ensureSchema(ctx, tx); err != nil {
			return result, err
		}
	} else if err = ensureLeasePrecision(ctx, tx); err != nil {
		return result, err
	}
	result.Folder, err = scope.folder(ctx, tx, views.Folder)
	if err != nil {
		return result, err
	}
	if err = scope.open(ctx, tx, views.ClientID, views.Open, now, true); err != nil {
		return result, err
	}
	rows, err := tx.QueryContext(ctx, `SELECT t.id,t.revision,t.state='seal',t.state='seal' AND t.client=?,
		EXISTS(SELECT 1 FROM private_tab_views v WHERE v.workspace=t.workspace AND v.author=t.author AND v.id=t.id AND v.client<>?)
		FROM private_tabs t WHERE t.workspace=? AND t.author=? AND t.data IS NOT NULL ORDER BY t.id LIMIT ?`,
		views.ClientID, views.ClientID, scope.Workspace, scope.Author, MaxTabs+1)
	if err != nil {
		return result, err
	}
	defer rows.Close()
	for rows.Next() {
		var item Header
		if err := rows.Scan(&item.ID, &item.Revision, &item.Sealed, &item.SealedByMe, &item.OtherOpen); err != nil {
			return result, err
		}
		if len(result.Tabs) >= MaxTabs {
			return result, ErrFull
		}
		result.Tabs = append(result.Tabs, item)
	}
	if err = rows.Err(); err != nil {
		return result, err
	}
	return result, tx.Commit()
}
