package main

import (
	"context"
	"database/sql"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"path/filepath"
	"slices"
	"time"

	"r6/server/internal/privatetabs"
	"r6/server/internal/publications"
)

// Only the author's explicitly selected, saved snapshots are eligible. A folder
// in the public tree never expands into another user's private documents.
type transferArchive struct {
	Name     string           `json:"name"`
	Archived string           `json:"archived"`
	Saved    bool             `json:"isSaved"`
	Location jsontext.Value   `json:"location"`
	Comments []jsontext.Value `json:"comments"`
	Rows     []struct {
		ID      string `json:"id"`
		Depth   int    `json:"depth"`
		Content []part `json:"content"`
	} `json:"rows"`
	Files []struct {
		ID    string `json:"id"`
		Asset asset  `json:"asset"`
		Bytes []byte `json:"bytes"`
	} `json:"files"`
}

func (p *transferPlan) loadPrivate(ctx context.Context, s *server) error {
	if len(p.Request.Private) == 0 {
		return nil
	}
	if p.Source.Role != "owner" || len(p.Request.Private) > privatetabs.MaxTabs {
		return errReadOnly
	}
	tx, err := p.SourceDB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var initialized bool
	if err := tx.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='private_tabs')").Scan(&initialized); err != nil {
		return err
	}
	if !initialized {
		return errConflict
	}
	p.PrivateAssets = make(map[string][]byte)
	p.PrivateFormats = make(map[string]string)
	remaining := maxPayload
	for id, revision := range p.Request.Private {
		if !uuid.MatchString(id) || revision < 1 || !slices.Contains(p.Request.Entries, id) {
			return errInvalid
		}
		if _, exists := p.Entries[id]; exists {
			return errConflict
		}
		var raw []byte
		err := tx.QueryRowContext(ctx, `SELECT data FROM private_tabs
   WHERE workspace=? AND author=? AND id=? AND revision=? AND state='write'`,
			p.Source.ID, p.User, id, revision).Scan(&raw)
		if errors.Is(err, sql.ErrNoRows) {
			return errConflict
		}
		if err != nil {
			return err
		}
		dir := filepath.Join(s.root, p.Source.ID)
		scope := privateScope(p.Source.ID, p.User, id)
		files, err := privateFiles(raw)
		if err != nil {
			return err
		}
		size, err := privateArchiveSize(raw, files, originalBytes)
		if err != nil || size > remaining {
			return errTooLarge
		}
		remaining -= size
		web, err := publications.Current(ctx, tx, p.User, id, false)
		if err != nil {
			return err
		}
		if p.Request.Move && web.Token != "" && (web.ExpiresAt == 0 || web.ExpiresAt > time.Now().Unix()) {
			return transferBlock("transfer-published")
		}
		// Keep separated originals out of Base64, even during a cross-space move.
		compact, err := s.renderPrivate(ctx, dir, scope, raw, files, true)
		if err != nil {
			return err
		}
		var archive transferArchive
		if err := json.Unmarshal(compact, &archive, json.RejectUnknownMembers(true)); err != nil || len(archive.Files) != len(files) || !archive.Saved || archive.Archived != "" {
			return errInvalid
		}
		if p.Request.Move && len(archive.Comments) > 0 {
			return transferBlock("transfer-comments")
		}
		for i, f := range files {
			if !f.external(raw) {
				continue
			}
			archive.Files[i].Bytes, err = s.readPrivateFile(ctx, dir, scope, f.Asset)
			if err != nil {
				return err
			}
		}
		doc, err := archive.read(p, id)
		if err != nil {
			return err
		}
		p.Entries[id] = doc
	}
	return nil
}

func (a transferArchive) read(p *transferPlan, id string) (change, error) {
	doc := change{ID: id, Kind: "document", Name: a.Name, Removed: []string{}}
	if len(a.Rows) == 0 || len(a.Rows) > maxRows {
		return doc, errInvalid
	}
	assets := map[string]string{}
	for _, f := range a.Files {
		desc := f.Asset
		if !uuid.MatchString(f.ID) || assets[f.ID] != "" || desc.Size == nil || int64(len(f.Bytes)) != *desc.Size ||
			desc.Hash != contentHash(f.Bytes) || desc.Format == "" || len(desc.Format) > 255 {
			return doc, errInvalid
		}
		assets[f.ID] = desc.Hash
		p.PrivateAssets[desc.Hash] = f.Bytes
		p.PrivateFormats[desc.Hash] = desc.Format
	}
	var parents []string
	seen := map[string]bool{}
	for i, r := range a.Rows {
		if !uuid.MatchString(r.ID) || seen[r.ID] || r.Depth < 0 || r.Depth > len(parents) || r.Content == nil {
			return doc, errInvalid
		}
		seen[r.ID] = true
		parents = parents[:r.Depth]
		rank, err := json.Marshal(legacyRank(int64(i)))
		if err != nil {
			return doc, err
		}
		item := row{ID: r.ID, Rank: rank}
		if r.Depth > 0 {
			parent := parents[r.Depth-1]
			item.Parent = &parent
		}
		parents = append(parents, r.ID)
		for j, part := range r.Content {
			if part.Asset == nil {
				continue
			}
			digest, ok := assets[*part.Asset]
			if !ok {
				return doc, errInvalid
			}
			r.Content[j].Asset = &digest
		}
		item.Content, err = json.Marshal(r.Content)
		if err != nil {
			return doc, err
		}
		doc.Rows = append(doc.Rows, item)
	}
	return doc, nil
}

// The caller has already committed the destination. Close exactly the revision
// that was reviewed, in the same source transaction as the ordinary entries.
func (p *transferPlan) retirePrivate(ctx context.Context, tx *sql.Tx) (int64, error) {
	if !p.Request.Move {
		return 0, nil
	}
	var freed int64
	for id, rev := range p.Request.Private {
		var size int64
		args := []any{p.Source.ID, p.User, id}
		if err := tx.QueryRowContext(ctx, "SELECT length(data) FROM private_tabs WHERE workspace=? AND author=? AND id=?", args...).Scan(&size); err != nil {
			return 0, err
		}
		if size <= 0 || size > maxPayload-freed {
			return 0, errConflict
		}
		if _, err := tx.ExecContext(ctx, "DELETE FROM private_tab_views WHERE workspace=? AND author=? AND id=?", args...); err != nil {
			return 0, err
		}
		if err := requireChange(tx.ExecContext(ctx, `UPDATE private_tabs SET data=NULL,state='close',writer=NULL,client=?
    WHERE workspace=? AND author=? AND id=? AND state='write' AND revision=?`, p.Request.RequestID, p.Source.ID, p.User, id, rev)); err != nil {
			return 0, err
		}
		freed += size
	}
	return freed, nil
}
