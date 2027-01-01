package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"time"
)

// The destination receipt and source marker each share a transaction with
// their event. A retry after a restart can distinguish a copy from a move.
const transferSchema = `CREATE TABLE IF NOT EXISTS transfer_receipts (
    id TEXT PRIMARY KEY, digest TEXT NOT NULL, result BLOB
) STRICT`

func (p *transferPlan) fingerprint() (string, error) {
	data, err := json.Marshal([]any{p.User, p.Source.ID, p.Request}, json.Deterministic(true))
	if err != nil {
		return "", err
	}
	return contentHash(data), nil
}

func hasTransferReceipts(ctx context.Context, db *sql.DB) (bool, error) {
	var exists bool
	err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='transfer_receipts')").Scan(&exists)
	return exists, err
}

func (p *transferPlan) receipt(ctx context.Context) (bool, error) {
	db := p.DestinationDB
	if ok, err := hasTransferReceipts(ctx, db); !ok || err != nil {
		return false, err
	}
	var digest string
	var data []byte
	err := db.QueryRowContext(ctx, "SELECT digest,result FROM transfer_receipts WHERE id=?", p.newID("add", "")).Scan(&digest, &data)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	replay, err := p.fingerprint()
	if err != nil {
		return false, err
	}
	if digest != replay {
		return false, errConflict
	}
	if err := json.Unmarshal(data, &p.Result); err != nil {
		return false, err
	}
	if p.Request.Move {
		p.Result.SourceRetained = true
		if ok, err := hasTransferReceipts(ctx, p.SourceDB); !ok || err != nil {
			return true, err
		}
		err := p.SourceDB.QueryRowContext(ctx, "SELECT NOT EXISTS(SELECT 1 FROM transfer_receipts WHERE id=? AND digest=?)", p.newID("remove", ""), digest).Scan(&p.Result.SourceRetained)
		return true, err
	}
	return true, nil
}

func writeTransferReceipt(ctx context.Context, tx *sql.Tx, id, digest string, result []byte) error {
	if _, err := tx.ExecContext(ctx, transferSchema); err != nil {
		return err
	}
	return requireChange(tx.ExecContext(ctx, "INSERT OR IGNORE INTO transfer_receipts VALUES(?,?,?)", id, digest, result))
}

func (p *transferPlan) prepareRemoval(ctx context.Context, tx *sql.Tx, body []byte, digest string) (int64, error) {
	if err := writeTransferReceipt(ctx, tx, p.outgoing.ID, digest, nil); err != nil {
		return 0, err
	}
	if len(p.outgoing.Changes) > 0 {
		for _, entry := range p.outgoing.Changes {
			if _, err := tx.ExecContext(ctx, "DELETE FROM rows WHERE document=?", entry.ID); err != nil {
				return 0, err
			}
			if err := requireChange(tx.ExecContext(ctx, "DELETE FROM entries WHERE id=? AND version=?", entry.ID, *entry.Base)); err != nil {
				return 0, err
			}
		}
		if _, err := checkEntries(ctx, tx); err != nil {
			return 0, err
		}
		// Removal is server-only. Untrusted POST /changes still rejects this kind.
		if err := requireChange(tx.ExecContext(ctx, `INSERT OR IGNORE INTO events(operation,digest,payload)
            VALUES(?,?,?)`, p.outgoing.ID, contentHash(body), string(body))); err != nil {
			return 0, err
		}
	}
	return p.retirePrivate(ctx, tx)
}

func (s *server) saveTransfer(r *http.Request, p *transferPlan) error {
	ctx := r.Context()
	add, err := encodeOperation(p.incoming)
	if err != nil {
		return err
	}
	if _, err := parse(add, p.Destination.ID); err != nil {
		return err
	}
	var remove []byte
	if len(p.outgoing.Changes) > 0 {
		remove, err = encodeOperation(p.outgoing)
		if err != nil {
			return err
		}
	}
	result, err := json.Marshal(p.Result)
	if err != nil {
		return err
	}
	digest, err := p.fingerprint()
	if err != nil {
		return err
	}
	// Reserve before either immediate transaction. A cold quota cache reads
	// and prunes both workspace databases under the sharing lock.
	size := int64(len(add) + len(result) + transferReceiptBytes)
	release, err := s.reserveBytes(ctx, p.Destination.OrganizationID, size)
	if err != nil {
		return err
	}
	var charged int64
	defer func() { release(charged) }()
	var sourceCharge int64
	if p.Request.Move {
		complete, err := s.reserveBytes(ctx, p.Source.OrganizationID, int64(len(remove)+transferReceiptBytes))
		if err != nil {
			return err
		}
		defer func() { complete(sourceCharge) }()
	}
	destDir := filepath.Join(s.root, p.Destination.ID)
	stage, err := os.MkdirTemp(destDir, ".transfer-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(stage)
	files, err := s.stageTransfer(ctx, p, stage)
	if err != nil {
		return err
	}
	defer func() { files.finish(charged != 0) }()
	if s.objects != nil && len(files) > 0 {
		if err := s.persistTransfer(r, p, files); err != nil {
			return err
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	// A disconnected client can retry the same request. Finish both DB commits
	// even if the socket closes while they are in progress.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), time.Minute)
	defer cancel()
	destTx, err := p.DestinationDB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer destTx.Rollback()
	if err := writeTransferReceipt(ctx, destTx, p.incoming.ID, digest, result); err != nil {
		return err
	}
	_, added, err := appendEvent(ctx, destTx, stage, p.incoming, eventFor(add), nil, nil, nil)
	if err != nil {
		return err
	}
	if !added {
		return errConflict
	}
	var sourceTx *sql.Tx
	var freed int64
	if p.Request.Move {
		sourceTx, err = p.SourceDB.BeginTx(ctx, nil)
		if err != nil {
			return err
		}
		defer sourceTx.Rollback()
		freed, err = p.prepareRemoval(ctx, sourceTx, remove, digest)
		if err != nil {
			return err
		}
	}
	if err := files.install(); err != nil {
		return err
	}
	if err := destTx.Commit(); err != nil {
		return err
	}
	charged = size
	s.notifyChange(destDir, p.incoming)
	if sourceTx != nil {
		// The source must only disappear after the destination event and its
		// receipt are durable. Never retry deletion against a later revision.
		if err := sourceTx.Commit(); err != nil {
			log.Printf("transfer source retained: %v", err)
			p.Result.SourceRetained = true
			return nil
		}
		sourceCharge = int64(len(remove)+transferReceiptBytes) - freed
		s.notifyWorkspace(filepath.Join(s.root, p.Source.ID))
	}
	return nil
}

const transferReceiptBytes = 128

func transferBytes(ctx context.Context, db *sql.DB) (int64, error) {
	if ok, err := hasTransferReceipts(ctx, db); !ok || err != nil {
		return 0, err
	}
	var size int64
	err := db.QueryRowContext(ctx, "SELECT count(*)*?+coalesce(sum(length(result)),0) FROM transfer_receipts", transferReceiptBytes).Scan(&size)
	return size, err
}
