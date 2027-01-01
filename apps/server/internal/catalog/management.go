package catalog

import (
	"context"
	"database/sql"
	_ "embed"
	"errors"
)

// A request authorizes one destination, workspace version and audience.
// Cancel/re-request issues a new ID even if neither audience has changed.
//
//go:embed management.sql
var managementSchema string

type ManagementAction string

const (
	ReviewManagement  ManagementAction = "review"
	RequestManagement ManagementAction = "request"
	CancelManagement  ManagementAction = "cancel"
	AcceptManagement  ManagementAction = "accept"
	DeclineManagement ManagementAction = "decline"
)

type ManagementChange struct {
	Preview        string           `json:"preview,omitempty"`
	Action         ManagementAction `json:"action"`
	OrganizationID string           `json:"organizationID"`
	Revision       string           `json:"revision"`
}

type ManagementOffer struct {
	WorkspaceID             string           `json:"workspaceID"`
	WorkspaceName           string           `json:"workspaceName"`
	OrganizationID          string           `json:"organizationID"`
	Revision                string           `json:"revision"`
	Sender                  string           `json:"sender"`
	Review                  ManagementReview `json:"review"`
	Stale                   bool             `json:"stale"`
	source, sender, preview string
}

func pendingTransfer(ctx context.Context, tx *sql.Tx, source string) (string, string, error) {
	var org, id string
	err := tx.QueryRowContext(ctx, "SELECT destination,id FROM management_requests WHERE workspace=?", source).Scan(&org, &id)
	if errors.Is(err, sql.ErrNoRows) {
		return "", "", nil
	}
	return org, id, err
}

func (s *Store) ManagementInbox(ctx context.Context, user string, web WebVersions) ([]ManagementOffer, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `SELECT r.workspace,coalesce(d.display_name,w.name),r.destination,r.id,u.email,
 r.source,r.sender,r.access_revision
 FROM management_requests r JOIN workspaces w ON w.id=r.workspace AND w.organization_id=r.source
 JOIN organizations o ON o.id=r.source JOIN users u ON u.id=r.sender
 JOIN memberships m ON m.organization_id=r.destination AND m.user_id=? AND m.role='admin'
 LEFT JOIN workspace_metadata d ON d.workspace_id=w.id WHERE coalesce(d.deleted,0)=0 ORDER BY r.rowid LIMIT ?`, user, MaxOrganizations*MaxSpaces)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	offers := []ManagementOffer{}
	for rows.Next() {
		var item ManagementOffer
		if err = rows.Scan(&item.WorkspaceID, &item.WorkspaceName, &item.OrganizationID, &item.Revision, &item.Sender, &item.source, &item.sender, &item.preview); err != nil {
			return nil, err
		}
		offers = append(offers, item)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	for i := range offers {
		item := &offers[i]
		access, err := readAccess(ctx, tx, item.WorkspaceID)
		if err != nil {
			return nil, err
		}
		item.Review, err = managementReview(ctx, tx, item.WorkspaceID, item.source, item.OrganizationID, item.sender, access, web)
		if err != nil {
			return nil, err
		}
		item.Stale = item.Review.Preview != item.preview
	}
	return offers, nil
}

func (s *Store) Manage(ctx context.Context, user, workspace string, change ManagementChange, published func(string) (bool, error), capacity func(string, string) error, web WebVersions, review *ManagementReview) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var source string
	var revision int64
	err = tx.QueryRowContext(ctx, `SELECT w.organization_id,coalesce(d.revision,0) FROM workspaces w
 LEFT JOIN workspace_metadata d ON w.id=d.workspace_id WHERE w.id=? AND coalesce(d.deleted,0)=0
 AND NOT EXISTS(SELECT 1 FROM purged_workspaces p WHERE p.id=w.id)`, workspace).Scan(&source, &revision)
	if err != nil {
		return err
	}
	dest := change.OrganizationID
	if source == dest {
		return sql.ErrNoRows
	}
	switch change.Action {
	case ReviewManagement, RequestManagement, CancelManagement:
		var one int
		if err = tx.QueryRowContext(ctx, "SELECT 1 FROM memberships WHERE organization_id=? AND user_id=? AND role='admin'", source, user).Scan(&one); err != nil {
			return err
		}
		access, err := readAccess(ctx, tx, workspace)
		if err != nil {
			return err
		}
		if change.Action == CancelManagement {
			if access.TransferID == "" || change.Revision != access.TransferID || access.TransferOrganizationID != dest {
				return ErrConflict
			}
			if _, err = tx.ExecContext(ctx, "DELETE FROM management_requests WHERE workspace=? AND destination=?", workspace, dest); err != nil {
				return err
			}
			return tx.Commit()
		}
		if err = tx.QueryRowContext(ctx, "SELECT 1 FROM memberships WHERE organization_id=? AND user_id=?", dest, user).Scan(&one); err != nil {
			return err
		}
		if change.Revision != access.Revision || access.TransferOrganizationID != "" {
			return ErrConflict
		}
		if err = transferable(ctx, tx, workspace, source, published); err != nil {
			return err
		}
		if err = checkTransferBlocks(ctx, tx, workspace, source, dest); err != nil {
			return err
		}
		*review, err = managementReview(ctx, tx, workspace, source, dest, user, access, web)
		if err != nil {
			return err
		}
		if change.Action == ReviewManagement {
			return nil
		}
		if review.Private != 0 || change.Preview != review.Preview {
			return ErrConflict
		}
		var count int
		if err = tx.QueryRowContext(ctx, "SELECT count(*) FROM management_requests WHERE destination=?", dest).Scan(&count); err != nil {
			return err
		}
		if count >= MaxSpaces {
			return ErrLimit
		}
		id, err := newID()
		if err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx, "INSERT INTO management_requests VALUES(?,?,?,?,?,?,?)", workspace, id, user, source, dest, review.Preview, revision)
		if err != nil {
			return err
		}
	case AcceptManagement, DeclineManagement:
		var previous, sender string
		err = tx.QueryRowContext(ctx, `SELECT r.access_revision,r.sender FROM management_requests r
  JOIN memberships m ON m.organization_id=r.destination AND m.role='admin' AND m.user_id=?1
  JOIN memberships a ON a.organization_id=r.source AND a.role='admin' AND a.user_id=r.sender
  JOIN memberships b ON b.organization_id=r.destination AND b.user_id=r.sender
  WHERE r.workspace=?2 AND r.source=?3 AND r.destination=?4 AND r.id=?5 AND r.revision=?6`,
			user, workspace, source, dest, change.Revision, revision).Scan(&previous, &sender)
		if err != nil {
			return err
		}
		if change.Action == AcceptManagement {
			if err = transferable(ctx, tx, workspace, source, published); err != nil {
				return err
			}
			access, err := readAccess(ctx, tx, workspace)
			if err != nil {
				return err
			}
			*review, err = managementReview(ctx, tx, workspace, source, dest, sender, access, web)
			if err != nil {
				return err
			}
			if review.Private != 0 || review.Preview != previous || change.Preview != previous {
				return ErrConflict
			}
			if err = checkTransferBlocks(ctx, tx, workspace, source, dest); err != nil {
				return err
			}
			if err = capacity(source, dest); err != nil {
				return err
			}
			if err = transferManagement(ctx, tx, workspace, source, dest); err != nil {
				return err
			}
		}
		if _, err = tx.ExecContext(ctx, "DELETE FROM management_requests WHERE workspace=?", workspace); err != nil {
			return err
		}
	default:
		return ErrReadOnly
	}
	return tx.Commit()
}

func transferable(ctx context.Context, tx *sql.Tx, space, source string, published func(string) (bool, error)) error {
	ok, err := published(space)
	if err != nil {
		return err
	}
	if !ok {
		return ErrConflict
	}
	primary, _, err := defaultInOrganization(ctx, tx, source, false, published)
	if err != nil {
		return err
	}
	if primary == space {
		return ErrConflict
	}
	return nil
}

// A change in administrator must not bypass a block or silently drop a grant.
func checkTransferBlocks(ctx context.Context, tx *sql.Tx, space, source, dest string) error {
	var conflict bool
	err := tx.QueryRowContext(ctx, `SELECT EXISTS(
        SELECT 1 FROM organization_blocks b JOIN (
            SELECT user_id FROM unblocked_paths WHERE workspace_id=?1
            UNION SELECT user_id FROM grants WHERE workspace_id=?1
            UNION SELECT user_id FROM memberships WHERE organization_id=?3 AND role='admin'
        ) p ON p.user_id=b.user_id WHERE b.organization_id IN (?2,?3))`,
		space, source, dest).Scan(&conflict)
	if err != nil {
		return err
	}
	if conflict {
		return ErrConflict
	}
	return nil
}

func transferManagement(ctx context.Context, tx *sql.Tx, space, source, dest string) error {
	var count int
	err := tx.QueryRowContext(ctx, "SELECT count(*) FROM workspaces WHERE organization_id=? AND id NOT IN (SELECT id FROM purged_workspaces)", dest).Scan(&count)
	if err != nil {
		return err
	}
	if count >= MaxSpaces {
		return ErrLimit
	}
	// Freeze the old organization's implicit grant. A new manager does not share
	// the space with its whole membership just by accepting responsibility.
	_, err = tx.ExecContext(ctx, `INSERT INTO organization_grants
 SELECT ?1,id,'editor' FROM organizations WHERE id=?2 AND personal_for_user_id IS NULL
 AND NOT EXISTS(SELECT 1 FROM workspace_access WHERE workspace_id=?1)`, space, source)
	if err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "INSERT OR IGNORE INTO workspace_access VALUES(?, '')", space); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "INSERT OR IGNORE INTO managed_moves VALUES(?)", space); err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, "UPDATE workspaces SET organization_id=? WHERE id=? AND organization_id=?", dest, space, source)
	return err
}
