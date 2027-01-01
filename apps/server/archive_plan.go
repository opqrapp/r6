package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"fmt"
	"maps"
	"math"
	"slices"
	"strings"

	guuid "github.com/google/uuid"
	"r6/server/internal/catalog"
)

type archivePlan struct {
	item    archiveItem
	ids     []string
	entries map[string]change
	idsJSON string
}

func (s *server) planArchive(ctx context.Context, db *sql.DB, user string, ws catalog.Workspace, id string) (archivePlan, error) {
	var p archivePlan
	entries, err := transferEntries(ctx, db)
	if err != nil {
		return p, err
	}
	root, ok := entries[id]
	if !ok {
		return p, sql.ErrNoRows
	}
	if root.Kind != "folder" && root.Kind != "document" {
		return p, errInvalid
	}
	p.entries = entries
	p.item = archiveItem{Workspace: ws.ID, ID: id, Kind: root.Kind, Name: root.Name, Org: ws.OrganizationID}
	if root.Parent != nil {
		p.item.Parent = *root.Parent
	}
	children := map[string][]string{}
	for _, entry := range entries {
		if entry.Parent != nil {
			children[*entry.Parent] = append(children[*entry.Parent], entry.ID)
		}
	}
	p.ids = []string{id}
	selected := map[string]string{}
	folders, docs, files := 0, 0, 0
	var titles []string
	for i := 0; i < len(p.ids); i++ {
		key := p.ids[i]
		c := entries[key]
		if c.Base == nil || selected[key] != "" {
			return p, errConflict
		}
		selected[key] = *c.Base
		switch c.Kind {
		case "document":
			docs++
			if root.Kind == "folder" && len(titles) < 3 {
				titles = append(titles, archiveTitle(c.Name))
			}
		case "folder":
			folders++
		case "file":
			files++
		default:
			return p, errInvalid
		}
		slices.Sort(children[key])
		p.ids = append(p.ids, children[key]...)
	}
	ids, err := json.Marshal(p.ids)
	if err != nil {
		return p, err
	}
	p.idsJSON = string(ids)
	if err = checkExternalReferences(ctx, db, p.idsJSON, selected); err != nil {
		if errors.Is(err, transferBlock("transfer-referenced")) {
			return p, archiveConflict("archive-referenced")
		}
		return p, err
	}
	var comments, shared, published int
	var commentSeq int64
	var publications string
	if err = db.QueryRowContext(ctx, `SELECT count(*) FROM projections WHERE document IN (SELECT value FROM json_each(?))`, p.idsJSON).Scan(&shared); err != nil {
		return p, err
	}
	if shared > 0 {
		if !ws.CanManage {
			return p, errReadOnly
		}
		if err = checkSharedPrivate(ctx, db, p.idsJSON); err != nil {
			return p, err
		}
	}
	if available, err := archiveTable(ctx, db, "comment_events"); err != nil {
		return p, err
	} else if available {
		err = db.QueryRowContext(ctx, `SELECT count(*),coalesce(max(seq),0) FROM comment_events WHERE document IN (SELECT value FROM json_each(?))`, p.idsJSON).Scan(&comments, &commentSeq)
		if err != nil {
			return p, err
		}
	}
	if available, err := archiveTable(ctx, db, "web_publications"); err != nil {
		return p, err
	} else if available {
		err = db.QueryRowContext(ctx, `SELECT count(*),json_group_array(json_array(token,version) ORDER BY token)
    FROM web_publications WHERE author='' AND document IN (SELECT value FROM json_each(?))`, p.idsJSON).Scan(&published, &publications)
		if err != nil {
			return p, err
		}
	}
	audience, err := s.catalog.ArchiveAudience(ctx, ws.ID, p.idsJSON)
	if err != nil {
		return p, err
	}
	p.item.ImpactKnown = true
	p.item.Team = audience.Team
	p.item.External = audience.External
	p.item.Direct = audience.Direct
	p.item.Published = published
	p.item.Count = len(p.ids)
	p.item.RestoreCount = p.item.Count
	path := ws.Name
	if root.Parent != nil {
		path += " › " + archiveTitle(entries[*root.Parent].Name)
	}
	p.item.Detail = path + " · " + fmt.Sprintf("컬렉션 %d개 · 문서 %d개%s · 파일 %d개", folders, docs, archiveTitles(titles, docs), files)
	if comments > 0 {
		p.item.Detail += " · 댓글 보관"
	}
	if audience.Direct > 0 || published > 0 {
		if !ws.CanManage {
			return p, errReadOnly
		}
		p.item.Detail += fmt.Sprintf(" · 직접 공유 %d건과 웹 게시 링크 %d개가 종료되며 복원되지 않습니다.", audience.Direct, published)
	}
	var ancestors, foldersInPath []string
	for parent := root.Parent; parent != nil; {
		folder, ok := entries[*parent]
		if !ok || folder.Base == nil || len(ancestors) >= len(entries) {
			return p, errConflict
		}
		if len(foldersInPath) < 4 {
			foldersInPath = append(foldersInPath, archiveTitle(folder.Name))
		}
		ancestors = append(ancestors, *folder.Base)
		parent = folder.Parent
	}
	if len(ancestors) > len(foldersInPath) {
		foldersInPath = append(foldersInPath, "…")
	}
	foldersInPath = append(foldersInPath, ws.Name)
	slices.Reverse(foldersInPath)
	p.item.Path = strings.Join(foldersInPath, " › ")
	p.item.Token, err = archiveToken(user, ws.ID, ws.Revision, ws.Role, id, selected, ancestors, commentSeq, audience.Roster, publications)
	if err != nil {
		return p, err
	}
	// The list adds a database-assigned number after confirmation. Budget
	// for the longest possible rowid before making the live tree unavailable.
	listed := p.item
	listed.Detail = archiveDetail(ws.RegistrationOrder, math.MaxInt64, listed.Detail)
	raw, err := json.Marshal(listed)
	if err != nil {
		return p, err
	}
	if len(raw)+1 > archivePageBudget {
		return p, errTooLarge
	}
	return p, nil
}

func archiveTable(ctx context.Context, db *sql.DB, name string) (bool, error) {
	var exists bool
	err := db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?)", name).Scan(&exists)
	return exists, err
}

// Store exactly the future creation event, including row identities, CRDT
// spans, and attachment descriptors. A restore never replays a stale base.
func (p archivePlan) snapshot(ctx context.Context, db *sql.DB) ([]byte, []byte, error) {
	restoreID, err := guuid.NewRandom()
	if err != nil {
		return nil, nil, err
	}
	removeID, err := guuid.NewRandom()
	if err != nil {
		return nil, nil, err
	}
	restore := operation{Workspace: p.item.Workspace, ID: strings.ToUpper(restoreID.String()), Seed: new(bool), Assets: []asset{}}
	remove := operation{Workspace: p.item.Workspace, ID: strings.ToUpper(removeID.String()), Seed: new(bool), Assets: []asset{}}
	digests := map[string]bool{}
	remaining := maxPayload
	for _, id := range p.ids {
		entry := p.entries[id]
		remove.Changes = append(remove.Changes, change{ID: id, Kind: "removed", Base: entry.Base, Name: entry.Name, Rows: []row{}, Removed: []string{}})
		entry.Base = nil
		entry.Rows = []row{}
		entry.Removed = []string{}
		if entry.Asset != nil {
			digests[*entry.Asset] = true
		}
		if entry.Kind == "document" {
			rows, err := snapshotRows(ctx, db, id)
			if err != nil {
				return nil, nil, err
			}
			entry.Rows = rows
			refs, err := references(rows)
			if err != nil {
				return nil, nil, err
			}
			for key := range refs {
				if hash.MatchString(key) {
					digests[key] = true
				}
			}
		}
		body, err := json.Marshal(entry, json.OmitZeroStructFields(true))
		if err != nil {
			return nil, nil, err
		}
		if len(body) > remaining {
			return nil, nil, errTooLarge
		}
		remaining -= len(body)
		restore.Changes = append(restore.Changes, entry)
	}
	for _, id := range slices.Sorted(maps.Keys(digests)) {
		a := asset{Hash: id}
		if err := db.QueryRowContext(ctx, "SELECT size,format FROM assets WHERE hash=?", id).Scan(&a.Size, &a.Format); err != nil {
			return nil, nil, err
		}
		restore.Assets = append(restore.Assets, a)
	}
	slices.Reverse(remove.Changes)
	saved, err := encodeOperation(restore)
	if err != nil {
		return nil, nil, err
	}
	// Only reversible removals may park pending comments locally. A transfer
	// has no future restore into the source, so clients must still block it.
	deletion, err := json.Marshal(struct {
		operation
		Archived bool `json:"archived"`
	}{remove, true}, json.OmitZeroStructFields(true))
	if len(deletion) > maxPayload {
		return nil, nil, errTooLarge
	}
	return saved, deletion, err
}
