package comments

import (
	"context"
	"database/sql"
	"errors"
)

// A successful model run yields either a reply or one immutable proposal.
// Proposals belong only to the requester, outside both shared event logs.
const proposalSchema = `CREATE TABLE IF NOT EXISTS agent_proposals (
	run TEXT PRIMARY KEY REFERENCES agent_runs(id),
	base TEXT NOT NULL, preview TEXT NOT NULL, destructive INTEGER NOT NULL,
	data BLOB NOT NULL, expires INTEGER NOT NULL
) STRICT`

const (
	MaxPreview        = 64 << 10
	maxPendingBytes   = 16 << 20
	maxPendingSeconds = 7 * 24 * 60 * 60
)

type Proposal struct {
	Run
	Base        string `json:"base"`
	Preview     string `json:"preview"`
	Destructive bool   `json:"destructive"`
	Data        []byte `json:"-"`
}

type Activity struct {
	Runs      []Run      `json:"runs"`
	Proposals []Proposal `json:"proposals,omitempty"`
}

func proposalsAvailable(ctx context.Context, db queryer) (bool, error) {
	var ok bool
	err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE name='agent_proposals' AND type='table')").Scan(&ok)
	return ok, err
}

func (p Proposal) Save(ctx context.Context, tx *sql.Tx) error {
	if len(p.Preview) == 0 || len(p.Preview) > MaxPreview || len(p.Data) == 0 || len(p.Data) > 3<<20 {
		return ErrTooLarge
	}
	if _, err := tx.ExecContext(ctx, proposalSchema); err != nil {
		return err
	}
	// Bound temporary data separately from the immutable workspace history.
	if _, err := tx.ExecContext(ctx, "DELETE FROM agent_proposals WHERE expires<=unixepoch()"); err != nil {
		return err
	}
	var used int64
	if err := tx.QueryRowContext(ctx, `SELECT coalesce(sum(octet_length(preview)+length(data)),0)
		FROM agent_proposals`).Scan(&used); err != nil {
		return err
	}
	if used > maxPendingBytes-int64(len(p.Preview))-int64(len(p.Data)) {
		return ErrTooLarge
	}
	if err := updateRun(ctx, tx, `UPDATE agent_runs SET status='succeeded' WHERE id=? AND status='running'`, p.ID); err != nil {
		return err
	}
	_, err := tx.ExecContext(ctx, `INSERT INTO agent_proposals(run,base,preview,destructive,data,expires)
		VALUES(?,?,?,?,?,unixepoch()+?)`, p.ID, p.Base, p.Preview, p.Destructive, p.Data, maxPendingSeconds)
	return err
}

// An edit or resolution invalidates even a preview already open on another device.
func (p Post) withdrawProposals(ctx context.Context, tx *sql.Tx) error {
	if ok, err := proposalsAvailable(ctx, tx); !ok || err != nil {
		return err
	}
	_, err := tx.ExecContext(ctx, `DELETE FROM agent_proposals WHERE run IN (
		SELECT j.id FROM agent_runs j JOIN comment_events m ON m.id=j.message
		WHERE j.thread=? AND (? OR m.seq >= (SELECT seq FROM comment_events WHERE id=?)))`,
		p.ThreadID, p.Resolved != nil, p.TargetID)
	return err
}

const pendingProposal = ` FROM agent_proposals p JOIN agent_runs j ON p.run=j.id
	WHERE j.status='succeeded' AND p.expires>unixepoch() AND j.requester=? AND ` + currentRevision

func ListActivity(ctx context.Context, db *sql.DB, actor, doc, thread, revisions string) (Activity, error) {
	var a Activity
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return a, err
	}
	defer tx.Rollback()
	a.Runs, err = listRuns(ctx, tx, actor, doc, thread, revisions)
	if err != nil {
		return a, err
	}
	if ok, err := proposalsAvailable(ctx, tx); !ok || err != nil {
		return a, err
	}
	rows, err := tx.QueryContext(ctx, `SELECT j.id,j.message,j.agent,j.name,p.base,p.preview,p.destructive`+
		pendingProposal+` AND j.document=? AND (?='' OR j.thread=?) ORDER BY j.rowid DESC LIMIT 64`,
		actor, revisions, doc, thread, thread)
	if err != nil {
		return a, err
	}
	defer rows.Close()
	remaining := 1 << 20
	for rows.Next() {
		var p Proposal
		if err := rows.Scan(&p.ID, &p.MessageID, &p.AgentID, &p.Name, &p.Base, &p.Preview, &p.Destructive); err != nil {
			return a, err
		}
		if len(p.Preview) > remaining {
			break
		}
		remaining -= len(p.Preview)
		a.Proposals = append(a.Proposals, p)
	}
	return a, rows.Err()
}

func Pending(ctx context.Context, db *sql.DB, actor, id, revisions string) (Proposal, error) {
	var p Proposal
	if ok, err := proposalsAvailable(ctx, db); err != nil {
		return p, err
	} else if !ok {
		return p, ErrConflict
	}
	err := db.QueryRowContext(ctx, `SELECT j.id,j.message,j.agent,j.name,j.revision,j.thread,j.document,j.requester,p.base,p.data`+
		pendingProposal+` AND j.id=?`, actor, revisions, id).Scan(&p.ID, &p.MessageID, &p.AgentID, &p.Name,
		&p.Revision, &p.Thread, &p.Document, &p.Requester, &p.Base, &p.Data)
	if errors.Is(err, sql.ErrNoRows) {
		return p, ErrConflict
	}
	return p, err
}

// Reclaim the run solely inside the transaction that will publish its reply.
// Losing a race with rejection or another approval always aborts the edit.
func (p Proposal) Consume(ctx context.Context, tx *sql.Tx, approve bool) error {
	if err := updateRun(ctx, tx, `DELETE FROM agent_proposals WHERE run=? AND expires>unixepoch()`, p.ID); err != nil {
		return err
	}
	status := "cancelled"
	if approve {
		status = "running"
	}
	return updateRun(ctx, tx, `UPDATE agent_runs SET status=? WHERE id=? AND requester=? AND status='succeeded'`, status, p.ID, p.Requester)
}
