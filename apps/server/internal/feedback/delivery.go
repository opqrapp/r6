package feedback

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"log"
	"time"
)

func (b *Inbox) expire(ctx context.Context, now time.Time) error {
	// Bound each rollback journal even after a long outage with large photos.
	const batch = 4
	for {
		result, err := b.db.ExecContext(ctx, `UPDATE inbox SET photo=NULL,body=NULL,
            issue=CASE WHEN state='local' THEN NULL ELSE issue END
            WHERE rowid IN (SELECT rowid FROM inbox WHERE created<=?
                AND (photo IS NOT NULL OR body IS NOT NULL OR (state='local' AND issue IS NOT NULL))
                LIMIT ?)`, now.Add(-retention).Unix(), batch)
		if err != nil {
			return err
		}
		if n, err := result.RowsAffected(); err != nil || n < batch {
			return err
		}
	}
}

// The channel is a notification only. SQLite holds every pending receipt.
func (b *Inbox) signal() {
	select {
	case b.wake <- struct{}{}:
	default:
	}
}

// One worker per server. Delay retries before preparation, but keep the job
// repeatable during uploads. Only issue creation requires reconciliation.
func (b *Inbox) deliver(ctx context.Context, p Publisher, origin string, now time.Time) error {
	var receipt string
	var payload []byte
	var uncertain, photo, text bool
	err := b.db.QueryRowContext(ctx, `SELECT receipt,CASE WHEN state='queued' THEN issue END,state='uncertain',
        photo IS NOT NULL AND created>?1,body IS NOT NULL AND created>?1
        FROM inbox WHERE state IN ('queued','uncertain') AND due<=?2 ORDER BY due LIMIT 1`,
		now.Add(-retention).Unix(), now.Unix()).Scan(&receipt, &payload, &uncertain, &photo, &text)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	_, err = b.db.ExecContext(ctx, "UPDATE inbox SET due=? WHERE receipt=?", now.Add(5*time.Minute).Unix(), receipt)
	if err != nil {
		return err
	}
	// Recheck the queue after this attempt, including any coalesced submissions.
	b.signal()
	job, cancel := context.WithTimeout(ctx, 3*time.Minute)
	defer cancel()
	// Shutdown may cancel a request before the issue POST. Record a
	// definitive result even if the worker context is already canceled.
	finish := func(query string) error {
		commit, stop := context.WithTimeout(context.WithoutCancel(ctx), 2*time.Second)
		defer stop()
		_, err := b.db.ExecContext(commit, query, receipt)
		return err
	}
	const published = "UPDATE inbox SET state='published',issue=NULL WHERE receipt=?"
	if uncertain {
		found, err := p.Lookup(job, receipt)
		if err != nil || !found {
			log.Printf("feedback %s needs reconciliation; lookup only", receipt)
			return nil
		}
		return finish(published)
	}
	var issue Issue
	if err := json.Unmarshal(payload, &issue); err != nil {
		return err
	}
	if origin != "" {
		base := origin + "/v1/feedback-files/" + receipt + "/"
		if photo {
			issue.PhotoURL = base + string(Photo)
		}
		if text {
			issue.TextURL = base + string(Text)
		}
	}
	err = p.Publish(job, issue, func() error {
		_, err := b.db.ExecContext(job, "UPDATE inbox SET state='uncertain' WHERE receipt=?", receipt)
		return err
	})
	if err != nil {
		if errors.Is(err, ErrUncertain) {
			log.Printf("feedback %s delivery unknown; lookup only", receipt)
			return nil
		}
		log.Printf("feedback %s publication deferred", receipt)
		return finish("UPDATE inbox SET state='queued' WHERE receipt=?")
	}
	return finish(published)
}

func (b *Inbox) Run(ctx context.Context, p Publisher, origin string) {
	// Expiration continues if publishing is disabled or credentials are removed.
	ticks := time.NewTicker(5 * time.Second)
	defer ticks.Stop()
	var nextExpiry time.Time
	for {
		now := time.Now()
		if !now.Before(nextExpiry) {
			if err := b.expire(ctx, now); err != nil {
				log.Print("feedback expiry failed")
			} else {
				nextExpiry = now.Add(time.Minute)
			}
		}
		if !b.local && p != nil {
			if err := b.deliver(ctx, p, origin, now); err != nil && ctx.Err() == nil {
				log.Print("feedback queue unavailable")
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-ticks.C:
		case <-b.wake:
		}
	}
}
