package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json/v2"
	"path/filepath"
)

// Revoking a direct document share would orphan the guest's private drafts.
func checkSharedPrivate(ctx context.Context, db *sql.DB, ids string) error {
	if exists, err := archiveTable(ctx, db, "private_tabs"); err != nil || !exists {
		return err
	}
	var live bool
	err := db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM private_tabs t
 JOIN projections p ON p.id=t.workspace WHERE t.data IS NOT NULL
 AND p.document IN (SELECT value FROM json_each(?)))`, ids).Scan(&live)
	if err != nil {
		return err
	}
	if live {
		return archiveConflict("archive-shared-private")
	}
	return nil
}

func cancelArchivedWork(ctx context.Context, tx *sql.Tx, ids string) error {
	var runs, proposals bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE name='agent_runs'),
 EXISTS(SELECT 1 FROM sqlite_schema WHERE name='agent_proposals')`).Scan(&runs, &proposals); err != nil {
		return err
	}
	if !runs {
		return nil
	}
	if proposals {
		if _, err := tx.ExecContext(ctx, `DELETE FROM agent_proposals WHERE run IN
    (SELECT id FROM agent_runs WHERE document IN (SELECT value FROM json_each(?)))`, ids); err != nil {
			return err
		}
	}
	_, err := tx.ExecContext(ctx, `UPDATE agent_runs SET status='cancelled' WHERE status IN ('queued','running','failed')
 AND document IN (SELECT value FROM json_each(?))`, ids)
	return err
}

// A target could have been transferred or purged since the source was archived.
// Keep the original label as text, without assigning an unrelated live link.
func restoreLinks(ctx context.Context, db *sql.DB, op operation) error {
	live := make(map[string]bool, len(op.Changes))
	for _, entry := range op.Changes {
		live[entry.ID] = true
	}
	for _, entry := range op.Changes {
		for i := range entry.Rows {
			r := &entry.Rows[i]
			if !bytes.Contains(r.Content, []byte("file_id")) && !bytes.Contains(r.Content, []byte(`\u`)) {
				continue
			}
			var parts []part
			if err := json.Unmarshal(r.Content, &parts, json.RejectUnknownMembers(true)); err != nil {
				return err
			}
			changed := false
			for j, p := range parts {
				if p.File == nil {
					continue
				}
				target := *p.File
				ok, seen := live[target]
				if !seen {
					var archived bool
					err := db.QueryRowContext(ctx, `SELECT
                      EXISTS(SELECT 1 FROM entries WHERE id=?1 AND kind IN ('file','document')),
                      EXISTS(SELECT 1 FROM archive_entries e JOIN archive_roots r ON r.id=e.root WHERE e.id=?1)`, target).Scan(&ok, &archived)
					if err != nil {
						return err
					}
					if archived {
						return archiveConflict("archive-link-pending")
					}
					live[target] = ok
				}
				if ok {
					continue
				}
				name := "연결된 항목"
				if p.Name != nil && *p.Name != "" && validText(*p.Name, false) {
					name = *p.Name
				}
				parts[j] = part{Type: "text", Text: &name}
				changed = true
			}
			if changed {
				data, err := json.Marshal(parts, json.OmitZeroStructFields(true))
				if err != nil {
					return err
				}
				r.Content = data
				r.CRDT = nil
			}
		}
	}
	return nil
}

// Measure the same blobs as countBytes before the FK cascade and publication
// trigger retire them. Apply the credit only after the transaction commits.
func archiveReleasedBytes(ctx context.Context, tx *sql.Tx, ids string) (int64, error) {
	var projections, web int64
	var available bool
	err := tx.QueryRowContext(ctx, `SELECT coalesce(sum(octet_length(e.body)),0),
 EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='web_publications')
 FROM projected_events e JOIN projections p ON e.workspace=p.id
 WHERE p.document IN (SELECT value FROM json_each(?))`, ids).Scan(&projections, &available)
	if err != nil {
		return 0, err
	}
	if available {
		err = tx.QueryRowContext(ctx, `SELECT coalesce(sum(length(snapshot)),0) FROM web_publications
 WHERE author='' AND document IN (SELECT value FROM json_each(?))`, ids).Scan(&web)
		if err != nil {
			return 0, err
		}
	}
	if web < 0 || projections < 0 || web > maxOrganizationBytes-projections {
		return 0, errStorage
	}
	return projections + web, nil
}

// A restore can only reopen drafts for current members and direct recipients.
// Keep old private bytes untouched after a departure or grant revocation.
// The caller holds workspaceWrites across this check and the catalog purge.
func (s *server) checkArchivePrivate(ctx context.Context, db *sql.DB, source string) error {
	if exists, err := archiveTable(ctx, db, "private_tabs"); err != nil || !exists {
		return err
	}
	if _, err := db.ExecContext(ctx, "ATTACH DATABASE ? AS directory", filepath.Join(s.root, "catalog.sqlite")); err != nil {
		return err
	}
	var live bool
	err := db.QueryRowContext(ctx, `WITH members AS (
  SELECT m.user_id FROM directory.memberships m JOIN directory.workspaces w
    ON m.organization_id=w.organization_id WHERE w.id=?1
 ), scopes(workspace,author) AS (
  SELECT ?1,user_id FROM members
  UNION ALL
  SELECT CASE WHEN g.document='' THEN ?1 ELSE g.id END,g.user_id
  FROM directory.grants g WHERE g.workspace_id=?1
    AND NOT EXISTS (SELECT 1 FROM members m WHERE m.user_id=g.user_id)
    AND (g.document='' OR EXISTS (SELECT 1 FROM projections p JOIN entries e ON e.id=p.document
          WHERE p.id=g.id AND p.document=g.document AND e.kind='document'))
 ) SELECT EXISTS(SELECT 1 FROM scopes s JOIN private_tabs t
  ON t.workspace=s.workspace AND t.author=s.author WHERE t.data IS NOT NULL)`, source).Scan(&live)
	if err != nil {
		return err
	}
	if live {
		return archiveConflict("archive-private")
	}
	return nil
}
