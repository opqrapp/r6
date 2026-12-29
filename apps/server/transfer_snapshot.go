package main

import (
	"context"
	"encoding/json/v2"
	"maps"
	"slices"
)

// Remap every entry and row. A copied document has no shared operation history,
// cursor identity, CRDT state, or live link back to its source.
func (p *transferPlan) snapshots(ctx context.Context) error {
	p.incoming = operation{Workspace: p.Destination.ID, ID: p.newID("add", ""), Seed: new(bool), Assets: []asset{}}
	p.outgoing = operation{Workspace: p.Source.ID, ID: p.newID("remove", ""), Seed: new(bool), Assets: []asset{}}
	digests := map[string]bool{}
	remaining := maxPayload
	for i, id := range p.selected {
		entry := p.Entries[id]
		c := change{ID: p.Result.IDs[id], Kind: entry.Kind, Name: p.Result.Names[id], Asset: entry.Asset, Parent: p.Request.Parent, Rows: []row{}, Removed: []string{}}
		if i >= len(p.Request.Entries) {
			parent := p.Result.IDs[*entry.Parent]
			c.Parent = &parent
		}
		if c.Asset != nil {
			digests[*c.Asset] = true
		}
		if c.Kind == "document" {
			var err error
			c.Rows, err = p.copyRows(ctx, entry, digests, &remaining)
			if err != nil {
				return err
			}
		}
		p.incoming.Changes = append(p.incoming.Changes, c)
		if p.Request.Move && entry.Base != nil {
			p.outgoing.Changes = append(p.outgoing.Changes, change{ID: id, Kind: "removed", Base: entry.Base, Name: entry.Name, Rows: []row{}, Removed: []string{}})
		}
	}
	// Children retire before their parents on peers with strict foreign keys.
	slices.Reverse(p.outgoing.Changes)
	for _, digest := range slices.Sorted(maps.Keys(digests)) {
		a := asset{Hash: digest}
		if !hash.MatchString(digest) {
			return errInvalid
		}
		if bytes, ok := p.PrivateAssets[digest]; ok {
			size := int64(len(bytes))
			a.Size, a.Format = &size, p.PrivateFormats[digest]
		} else if err := p.SourceDB.QueryRowContext(ctx, "SELECT size,format FROM assets WHERE hash=?", digest).Scan(&a.Size, &a.Format); err != nil {
			return err
		}
		if *a.Size < 0 || *a.Size > maxAsset || len(a.Format) == 0 || len(a.Format) > 255 {
			return errInvalid
		}
		p.incoming.Assets = append(p.incoming.Assets, a)
	}
	return nil
}

func (p *transferPlan) copyRows(ctx context.Context, entry change, digests map[string]bool, remaining *int) ([]row, error) {
	rows := entry.Rows
	if entry.Base != nil {
		var err error
		rows, err = snapshotRows(ctx, p.SourceDB, entry.ID)
		if err != nil {
			return nil, err
		}
	}
	for i := range rows {
		r := &rows[i]
		r.ID = p.newID(entry.ID, r.ID)
		if r.Parent != nil {
			parent := p.newID(entry.ID, *r.Parent)
			r.Parent = &parent
		}
		r.CRDT = nil
		// Empty rows still carry their ID and order key in the single event.
		metadata := len(r.ID) + len(r.Rank)
		if metadata > *remaining {
			return nil, errTooLarge
		}
		*remaining -= metadata
		if len(r.Content) > *remaining {
			return nil, errTooLarge
		}
		var parts []part
		if json.Unmarshal(r.Content, &parts, json.RejectUnknownMembers(true)) != nil || parts == nil {
			return nil, errInvalid
		}
		textLimit := *remaining
		for j, element := range parts {
			if element.Asset != nil {
				digests[*element.Asset] = true
			}
			if element.Type != "link" || element.File == nil {
				continue
			}
			id := *element.File
			if mapped := p.Result.IDs[id]; mapped != "" {
				parts[j].File = &mapped
				continue
			}
			// A live link is scoped to one workspace. Only its visible title travels.
			target := p.Entries[id]
			name := target.Name
			if target.Base != nil {
				p.pathVersions[p.Source.ID+id] = target.Base
			}
			if name == "" && element.Name != nil {
				name = *element.Name
			}
			if name == "" {
				name = "새 페이지"
			}
			if len(name) > textLimit {
				return nil, errTooLarge
			}
			textLimit -= len(name)
			parts[j] = part{Type: "text", Text: &name}
			p.Result.ExternalLinks++
		}
		content, err := json.Marshal(parts, json.OmitZeroStructFields(true))
		if err != nil {
			return nil, err
		}
		if len(content) > *remaining {
			return nil, errTooLarge
		}
		*remaining -= len(content)
		r.Content = content
	}
	return rows, nil
}
