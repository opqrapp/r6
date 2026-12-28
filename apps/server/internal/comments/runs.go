package comments

import (
	"context"
	"database/sql"
	"errors"
	"strings"

	"github.com/google/uuid"
)

// No prompt, secret or duplicate comment text in the work queue. A run and its
// eventual reply share an ID. Commit records the reply and success atomically.
const runSchema = `
CREATE TABLE IF NOT EXISTS agent_runs (
	id TEXT PRIMARY KEY,
	message TEXT NOT NULL REFERENCES comment_events(id),
	thread TEXT NOT NULL, document TEXT NOT NULL, requester TEXT NOT NULL,
	agent TEXT NOT NULL, name TEXT NOT NULL, revision TEXT NOT NULL,
	status TEXT NOT NULL CHECK(status IN ('queued','running','failed','cancelled','succeeded')),
	worker TEXT NOT NULL DEFAULT '',
	UNIQUE(message,agent)
) STRICT;
CREATE INDEX IF NOT EXISTS active_runs ON agent_runs(status,thread);
CREATE INDEX IF NOT EXISTS requester_runs ON agent_runs(requester,document);
`

type Run struct {
	ID        string `json:"id"`
	MessageID string `json:"messageID"`
	AgentID   string `json:"agentID"`
	Name      string `json:"name"`
	Status    string `json:"status,omitempty"`
	Revision  string `json:"-"`
	Thread    string `json:"-"`
	Document  string `json:"-"`
	Requester string `json:"-"`
}

func runsAvailable(ctx context.Context, db queryer) (bool, error) {
	var ok bool
	err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE name='agent_runs' AND type='table')").Scan(&ok)
	return ok, err
}

func (p Post) recordRuns(ctx context.Context, tx *sql.Tx, user string, agents map[string]string) error {
	if p.IsAgent {
		return updateRun(ctx, tx, `UPDATE agent_runs SET status='succeeded'
			WHERE id=? AND thread=? AND document=? AND agent=? AND status='running'`, p.ID, p.ThreadID, p.DocumentID, user)
	}
	if p.TargetID != nil || p.Resolved != nil {
		if ok, err := runsAvailable(ctx, tx); !ok || err != nil {
			return err
		}
		// Cancel an in-flight answer if its history may contain withdrawn text.
		// Discussion never includes replies posted after the request.
		if p.TargetID != nil || *p.Resolved {
			_, err := tx.ExecContext(ctx, `UPDATE agent_runs SET status='cancelled' WHERE thread=?1 AND
				status IN ('queued','running','failed') AND (?2 OR message=?3 OR
					(status='running' AND (SELECT seq FROM comment_events WHERE id=?3) <
						(SELECT seq FROM comment_events WHERE id=agent_runs.message)))`,
				p.ThreadID, p.Resolved != nil, p.TargetID)
			if err != nil {
				return err
			}
			return p.withdrawProposals(ctx, tx)
		}
		return nil
	}
	if len(agents) == 0 {
		return nil
	}
	if _, err := tx.ExecContext(ctx, runSchema); err != nil {
		return err
	}
	for _, id := range p.Mentions {
		name, ok := agents[id]
		if !ok {
			continue
		}
		run, err := uuid.NewRandom()
		if err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx, `INSERT INTO agent_runs(id,message,thread,document,requester,agent,name,revision,status)
			VALUES(?,?,?,?,?,?,?,?,'queued')`, strings.ToUpper(run.String()), p.ID, p.ThreadID, p.DocumentID, user, id, name, p.AgentRevisions[id])
		if err != nil {
			return err
		}
	}
	return nil
}

type runWriter interface {
	ExecContext(context.Context, string, ...any) (sql.Result, error)
}

func updateRun(ctx context.Context, db runWriter, query string, args ...any) error {
	res, err := db.ExecContext(ctx, query, args...)
	if err != nil {
		return err
	}
	if n, err := res.RowsAffected(); err != nil {
		return err
	} else if n != 1 {
		return ErrConflict
	}
	return nil
}

// Filter before LIMIT so retired revisions cannot hide active requests.
const currentRevision = "(agent,revision) IN (SELECT key,value FROM json_each(?))"

func listRuns(ctx context.Context, db *sql.Tx, actor, doc, thread, revisions string) ([]Run, error) {
	if ok, err := runsAvailable(ctx, db); !ok || err != nil {
		return nil, err
	}
	rows, err := db.QueryContext(ctx, `SELECT id,message,agent,name,status FROM agent_runs
		WHERE requester=? AND document=? AND (?='' OR thread=?) AND status IN ('queued','running','failed')
		AND `+currentRevision+` ORDER BY rowid DESC LIMIT 64`, actor, doc, thread, thread, revisions)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Run
	for rows.Next() {
		var r Run
		if err = rows.Scan(&r.ID, &r.MessageID, &r.AgentID, &r.Name, &r.Status); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func RetryRun(ctx context.Context, db *sql.DB, actor, id, revisions string) error {
	if ok, err := runsAvailable(ctx, db); err != nil {
		return err
	} else if !ok {
		return sql.ErrNoRows
	}
	return updateRun(ctx, db, `UPDATE agent_runs SET status='queued'
		WHERE requester=? AND id=? AND status='failed' AND `+currentRevision, actor, id, revisions)
}

// Only one server writes a workspace. Calls interrupted by a restart have an
// unknown billing outcome, so they require an explicit retry by the requester.
func Claim(ctx context.Context, db *sql.DB, worker string) (Run, error) {
	var r Run
	if ok, err := runsAvailable(ctx, db); err != nil {
		return r, err
	} else if !ok {
		return r, sql.ErrNoRows
	}
	if _, err := db.ExecContext(ctx, `UPDATE agent_runs SET status='failed' WHERE status='running' AND worker<>?`, worker); err != nil {
		return r, err
	}
	err := db.QueryRowContext(ctx, `UPDATE agent_runs SET status='running',worker=?
		WHERE rowid=(SELECT q.rowid FROM agent_runs q WHERE status='queued' AND NOT EXISTS
			(SELECT 1 FROM agent_runs a WHERE a.thread=q.thread AND a.status='running') ORDER BY q.rowid LIMIT 1)
		RETURNING id,message,agent,name,revision,thread,document,requester`, worker).
		Scan(&r.ID, &r.MessageID, &r.AgentID, &r.Name, &r.Revision, &r.Thread, &r.Document, &r.Requester)
	return r, err
}

func (r Run) Fail(ctx context.Context, db *sql.DB, cancelled bool) error {
	status := "failed"
	if cancelled {
		status = "cancelled"
	}
	err := updateRun(ctx, db, "UPDATE agent_runs SET status=? WHERE id=? AND status='running'", status, r.ID)
	// Cancelled by an edit or resolution.
	if errors.Is(err, ErrConflict) {
		return nil
	}
	return err
}
