package main

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json/v2"
	"time"

	"r6/server/internal/publications"
)

func publicationSummary(record publications.Record) publicationState {
	if record.Token == "" {
		return publicationState{}
	}
	return publicationState{Path: "/p/" + record.Token, Version: record.Version, Locked: len(record.Password) > 0, ExpiresAt: record.ExpiresAt}
}

func previewCopy(p publicationSnapshot) *publicationSnapshot {
	for id, file := range p.Files {
		file.Bytes = nil
		file.PrivateScope = ""
		p.Files[id] = file
	}
	return &p
}

func (t publicationTarget) status(ctx context.Context, tx *sql.Tx, record publications.Record, preview bool) (publicationState, error) {
	state := publicationSummary(record)
	if !preview {
		return state, nil
	}
	source, err := t.publicationSource(ctx, tx)
	if err != nil {
		return publicationState{}, err
	}
	state.Current = previewCopy(source)
	if record.Token != "" {
		var posted publicationSnapshot
		if err = json.Unmarshal(record.Snapshot, &posted); err != nil {
			return publicationState{}, err
		}
		state.Posted = previewCopy(posted)
	}
	return state, nil
}

func publicationID() string {
	var key [16]byte
	rand.Read(key[:])
	return hex.EncodeToString(key[:])
}

func (t *publicationTarget) prepare(ctx context.Context, tx *sql.Tx, record *publications.Record, in publicationChange, password []byte, budget int64) error {
	if in.Action == "create" || in.Action == "update" {
		source, err := t.publicationSource(ctx, tx)
		if err != nil {
			return err
		}
		if source.Source != in.Source {
			return errConflict
		}
		if t.author != "" && t.server.objects != nil {
			if err := t.detachCopies(source.Files, budget); err != nil {
				return err
			}
		}
		raw, err := json.Marshal(source)
		if err != nil {
			return err
		}
		if len(raw) > maxPayload {
			return errTooLarge
		}
		record.Snapshot, record.Size = raw, int64(len(raw))
		record.PublishedAt = time.Now().Unix()
		if in.Action == "create" {
			record.Token = t.route + publicationID()
		}
	}
	const latest = 253402300799 // Last whole second in year 9999.
	now := time.Now().Unix()
	if record.ExpiresAt != 0 && record.ExpiresAt <= now {
		return errConflict
	}
	if in.ExpiresAt != nil {
		if (*in.ExpiresAt != 0 && *in.ExpiresAt <= now) || *in.ExpiresAt > latest {
			return errInvalid
		}
		record.ExpiresAt = *in.ExpiresAt
	}
	if in.Duration != nil {
		if *in.Duration <= 0 || *in.Duration > latest-now {
			return errInvalid
		}
		record.ExpiresAt = now + *in.Duration
	}
	if in.Password != nil {
		record.Password = password
	}
	record.Version = publicationID()
	return nil
}
