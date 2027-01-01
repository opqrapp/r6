package main

import (
	"context"
	"database/sql"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"strconv"
	"strings"
)

// A public edition owns its private attachments. Ordinary workspace assets
// are immutable and remain in the workspace asset store at their original hash.
type publicationSnapshot struct {
	Title    string                     `json:"title"`
	Revision string                     `json:"revision"`
	Source   string                     `json:"source"`
	Rows     []publicationRow           `json:"rows"`
	Files    map[string]publicationFile `json:"files"`
}

type publicationFile struct {
	Size         int64  `json:"size"`
	Bytes        []byte `json:"bytes,omitzero"`
	PrivateScope string `json:"privateScope,omitzero"`
}

type publicationRow struct {
	ID      string             `json:"id"`
	Depth   int                `json:"depth"`
	Content publicationContent `json:"content"`
}

type publicationContent []part

// Keep the wire format as compact as WorkspacePart (no null style, href, etc.).
func (parts publicationContent) MarshalJSONTo(out *jsontext.Encoder) error {
	return json.MarshalEncode(out, []part(parts), json.OmitZeroStructFields(true))
}

func (t publicationTarget) publicationSource(ctx context.Context, tx *sql.Tx) (publicationSnapshot, error) {
	p := publicationSnapshot{Files: make(map[string]publicationFile)}
	var err error
	if t.author == "" {
		err = p.readWorkspace(ctx, tx, t)
	} else {
		err = p.readPersonal(ctx, tx, t)
	}
	if err != nil {
		return publicationSnapshot{}, err
	}

	// A comment, cursor or folder move must not count as a web edit. Attachment
	// hashes are already in the rows, including replacements with identical names.
	body, err := json.Marshal(struct {
		Title string
		Rows  []publicationRow
	}{p.Title, p.Rows})
	if err != nil {
		return publicationSnapshot{}, err
	}
	if len(body) > maxPayload {
		return publicationSnapshot{}, errTooLarge
	}
	p.Source = contentHash(body)
	return p, nil
}

func (p *publicationSnapshot) readWorkspace(ctx context.Context, tx *sql.Tx, t publicationTarget) error {
	document := t.document
	if err := tx.QueryRowContext(ctx, "SELECT name,version FROM entries WHERE id=? AND kind='document'",
		document).Scan(&p.Title, &p.Revision); err != nil {
		return err
	}
	rows, err := tx.QueryContext(ctx, `SELECT id,coalesce(parent,''),content FROM rows
		WHERE document=? ORDER BY parent,rank LIMIT ?`, document, maxRows+1)
	if err != nil {
		return err
	}
	defer rows.Close()
	children := make(map[string][]publicationRow)
	remaining, count := maxPayload, 0
	for rows.Next() {
		var r publicationRow
		var parent string
		var raw []byte
		if err := rows.Scan(&r.ID, &parent, &raw); err != nil {
			return err
		}
		if len(raw) > remaining || count >= maxRows {
			return errTooLarge
		}
		count++
		remaining -= len(raw)
		if err := json.Unmarshal(raw, &r.Content, json.RejectUnknownMembers(true)); err != nil {
			return errInvalid
		}
		children[parent] = append(children[parent], r)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	// Iterative preorder keeps deep outlines off the call stack. The query
	// already sorted each sibling list. Consume one row per iteration.
	p.Rows = make([]publicationRow, 0, count)
	stack := [][]publicationRow{children[""]}
	for len(stack) != 0 {
		depth := len(stack) - 1
		siblings := stack[depth]
		if len(siblings) == 0 {
			stack = stack[:depth]
			continue
		}
		r := siblings[0]
		r.Depth = depth
		stack[depth] = siblings[1:]
		p.Rows = append(p.Rows, r)
		stack = append(stack, children[r.ID])
	}
	if len(p.Rows) != count {
		return errConflict
	}
	return p.prepare(func(key string) (string, publicationFile, error) {
		var file publicationFile
		if !hash.MatchString(key) {
			return "", file, errInvalid
		}
		if err := tx.QueryRowContext(ctx, "SELECT size FROM assets WHERE hash=?", key).Scan(&file.Size); err != nil {
			return "", file, err
		}
		return key, file, t.server.requireLocal(t.dir, key, file.Size)
	})
}

// The private store holds an opaque archive. Read only public fields, verify
// saved status and resolve attachments exclusively inside this author's archive.
func (p *publicationSnapshot) readPersonal(ctx context.Context, tx *sql.Tx, t publicationTarget) error {
	var exists bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_schema
		WHERE type='table' AND name='private_tabs')`).Scan(&exists); err != nil {
		return err
	}
	if !exists {
		return sql.ErrNoRows
	}
	var revision int64
	var data []byte
	if err := tx.QueryRowContext(ctx, `SELECT revision,data FROM private_tabs
		WHERE workspace=? AND author=? AND id=? AND state='write'`, t.workspace, t.author, t.document).Scan(&revision, &data); err != nil {
		return err
	}
	var archive struct {
		Name     string           `json:"name"`
		Archived string           `json:"archived"`
		Saved    bool             `json:"isSaved"`
		Rows     []publicationRow `json:"rows"`
		Files    []struct {
			ID    string         `json:"id"`
			Asset asset          `json:"asset"`
			Bytes jsontext.Value `json:"bytes"`
		} `json:"files"`
	}
	if json.Unmarshal(data, &archive) != nil || !archive.Saved || archive.Archived != "" || strings.TrimSpace(archive.Name) == "" ||
		len(archive.Name) > 1024 || len(archive.Files) > maxRows {
		return errInvalid
	}
	p.Title, p.Rows, p.Revision = archive.Name, archive.Rows, strconv.FormatInt(revision, 10)
	index := make(map[string]int, len(archive.Files))
	files := make([]publicationFile, len(archive.Files))
	for i, f := range archive.Files {
		if !uuid.MatchString(f.ID) || f.Asset.Size == nil || *f.Asset.Size < 0 || *f.Asset.Size > maxPayload || !hash.MatchString(f.Asset.Hash) {
			return errInvalid
		}
		if _, duplicate := index[f.ID]; duplicate {
			return errInvalid
		}
		index[f.ID] = i
		file := publicationFile{Size: *f.Asset.Size}
		if string(f.Bytes) == `"`+privateMarker+`"` {
			file.PrivateScope = privateScope(t.workspace, t.author, t.document)
		} else if json.Unmarshal(f.Bytes, &file.Bytes) != nil || int64(len(file.Bytes)) != file.Size || contentHash(file.Bytes) != f.Asset.Hash {
			return errInvalid
		}
		files[i] = file
	}
	return p.prepare(func(key string) (string, publicationFile, error) {
		i, ok := index[key]
		if !ok {
			return "", publicationFile{}, errMissing
		}
		a, file := archive.Files[i].Asset, files[i]
		if file.PrivateScope != "" {
			if _, err := t.server.privateFilePath(ctx, t.dir, file.PrivateScope, a); err != nil {
				return "", publicationFile{}, err
			}
		}
		return a.Hash, file, nil
	})
}

// Validate even opaque private rows. Never publish a linked target's ID or
// display name. Only a directly referenced file is added to the manifest.
func (p *publicationSnapshot) prepare(resolve func(string) (string, publicationFile, error)) error {
	if len(p.Rows) == 0 || len(p.Rows) > maxRows {
		return errInvalid
	}
	seen := make(map[string]bool, len(p.Rows))
	assets := make(map[string]bool)
	keys := make(map[string]string)
	allowedDepth := 0
	for _, r := range p.Rows {
		if !uuid.MatchString(r.ID) || seen[r.ID] || r.Depth < 0 || r.Depth > allowedDepth || r.Content == nil {
			return errInvalid
		}
		seen[r.ID] = true
		allowedDepth = r.Depth + 1 // At most the validated row count.
		code := false
		for i := range r.Content {
			item := &r.Content[i]
			if item.Type == "link" {
				*item = part{Type: "link"}
				continue
			}
			if item.Asset != nil {
				id := *item.Asset
				key, ok := keys[id]
				if !ok {
					sum, file, err := resolve(id)
					if err != nil {
						return err
					}
					p.Files[sum] = file
					keys[id] = sum
					key = sum
				}
				item.Asset = &key
				assets[key] = true
			}
			if !item.valid(i, code, assets, nil) {
				return errInvalid
			}
			if item.Type == "style" {
				code = *item.Style == codeStyle
			}
			if item.Type == "text" {
				item.Caption, item.Name, item.Width = nil, nil, nil
				if item.Href != nil && localLinkReference.MatchString(*item.Href) {
					item.Href = nil
				}
			}
		}
	}
	return nil
}
