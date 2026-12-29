package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf8"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

type agentTask struct {
	server                  *server
	db                      *sql.DB
	source                  string
	run                     comments.Run
	cursor, version, guests string
	links                   map[string]agentResource
	fileVersions            []byte // JSON object of linked file IDs and versions, at most 24
	targets                 map[string]comments.Segment
	editableFiles           map[string]string // link to file ID, only after reading the entire file
	edits                   []agents.Edit
}

type agentResource struct {
	source string // section or verified asset digest
	fileID string // direct workspace file links only
}

type agentLink struct {
	Label    string `json:"label"`
	Link     string `json:"link"`
	Editable bool   `json:"editable,omitzero"`
}

type agentInput struct {
	comments.Discussion
	Resources    []agentLink      `json:"resources,omitempty"`
	SelectedRows []agentSelection `json:"selectedRows,omitempty"`
}

type agentQuery interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}

// A new invitation may hide the original quote. Discard the answer if the
// audience changed in flight. Reads and proposed edits pin the document version.
func (a *agentTask) scope(ctx context.Context, q agentQuery) (string, string, error) {
	var version, guests string
	var changed bool
	// Replacing a linked file does not advance the document version.
	err := q.QueryRowContext(ctx, `SELECT e.version,
		coalesce((SELECT group_concat(id,',' ORDER BY id) FROM projections WHERE document=e.id),''),
		EXISTS(SELECT 1 FROM json_each(CAST(? AS TEXT)) f LEFT JOIN entries x ON x.id=f.key WHERE x.version IS NOT f.value)
		FROM entries e JOIN agent_runs j ON j.document=e.id
		WHERE e.id=? AND e.kind='document' AND j.id=? AND j.status='running'`,
		a.fileVersions, a.run.Document, a.run.ID).Scan(&version, &guests, &changed)
	if err == nil && changed {
		err = comments.ErrConflict
	}
	return version, guests, err
}

func (a *agentTask) current(ctx context.Context, q agentQuery) error {
	v, g, err := a.scope(ctx, q)
	if err != nil {
		return err
	}
	if g != a.guests || (a.links != nil || len(a.edits) != 0) && v != a.version {
		return comments.ErrConflict
	}
	return nil
}

func (a *agentTask) input(ctx context.Context) (string, error) {
	tx, err := a.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	a.version, a.guests, err = a.scope(ctx, tx)
	if err != nil {
		return "", err
	}
	var input agentInput
	if input.Discussion, err = a.run.Discussion(ctx, tx); err != nil {
		return "", err
	}
	if input.AgentEdits {
		a.prepareEdits(&input)
	}
	if input.Cursor != "" {
		a.cursor = input.Cursor
		if input.Resources, err = a.resources(ctx, tx); err != nil {
			return "", err
		}
	}
	raw, err := json.Marshal(input)
	return string(raw), err
}

func (a *agentTask) resources(ctx context.Context, tx *sql.Tx) ([]agentLink, error) {
	var list []agentLink
	a.links = make(map[string]agentResource)
	add := func(label, resource, fileID string) {
		link := fmt.Sprintf("r6://document/%s/%d", a.run.Document, len(list)+1)
		a.links[link] = agentResource{resource, fileID}
		list = append(list, agentLink{label, link, a.targets != nil && fileID != ""})
	}
	add("Rows near the comment", "near", "")
	add("Comment row and its descendants", "branch", "")
	add("Beginning of document", "start", "")
	// A document-only invitation grants inline attachments, but not the
	// targets of workspace file links. Never follow a link to another document.
	rows, err := tx.QueryContext(ctx, `SELECT DISTINCT CASE WHEN p.value->>'type'='link' THEN f.asset ELSE p.value->>'asset_id' END AS digest,
		substr(CASE WHEN p.value->>'type'='link' THEN f.name ELSE coalesce(p.value->>'name','file') END,1,120),
		coalesce(f.id,''),coalesce(f.version,''),coalesce(asset.size,-1)
		FROM rows r JOIN json_each(r.content) p LEFT JOIN entries f
		ON f.id=p.value->>'file_id' AND f.kind='file' AND ?2
		LEFT JOIN assets asset ON asset.hash=f.asset
		WHERE r.document=?1 AND (p.value->>'type'='file' OR (p.value->>'type'='link' AND f.id IS NOT NULL))
		LIMIT 24`, a.run.Document, a.guests == "")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	versions := make(map[string]string)
	for rows.Next() {
		var digest, label, id, version string
		var size int64
		if err = rows.Scan(&digest, &label, &id, &version, &size); err != nil {
			return nil, err
		}
		if !hash.MatchString(digest) {
			return nil, errInvalid
		}
		if id != "" {
			versions[id] = version
		}
		// Partial reads still depend on the linked version but cannot enable edits.
		if size < 0 || size > readBytes {
			id = ""
		}
		add("Text file: "+label, digest, id)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	a.fileVersions, err = json.Marshal(versions)
	return list, err
}

func (a *agentTask) read(ctx context.Context, link string) (string, error) {
	resource, ok := a.links[link]
	if !ok {
		return "", errInvalid
	}
	s := a.server
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	if _, err := s.checkAgent(ctx, a.source, a.run); err != nil {
		return "", err
	}
	tx, err := a.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	if err = a.current(ctx, tx); err != nil {
		return "", err
	}
	if hash.MatchString(resource.source) {
		text, complete, err := readTextAsset(filepath.Join(s.root, a.source, "assets", resource.source))
		if err == nil && complete && a.targets != nil && resource.fileID != "" && a.guests == "" {
			a.editableFiles[link] = resource.fileID
		}
		return text, err
	}
	return a.readRows(ctx, tx, resource.source)
}

const readBytes = 32 << 10

func truncatedRead(body string) string {
	const marker = "\n[truncated]"
	end := readBytes - len(marker)
	for !utf8.RuneStart(body[end]) {
		end--
	}
	return body[:end] + marker
}

func readTextAsset(path string) (text string, complete bool, err error) {
	file, err := os.Open(path)
	if err != nil {
		return "", false, err
	}
	defer file.Close()
	raw, err := io.ReadAll(io.LimitReader(file, readBytes+1))
	if err != nil {
		return "", false, err
	}
	more := len(raw) > readBytes
	if more {
		raw = raw[:readBytes]
		for i := 0; i < utf8.UTFMax-1 && !utf8.Valid(raw); i++ {
			raw = raw[:len(raw)-1]
		}
	}
	if !utf8.Valid(raw) || strings.ContainsRune(string(raw), 0) {
		return "Not a UTF-8 text file.", false, nil
	}
	if more {
		return truncatedRead(string(raw)), false, nil
	}
	return string(raw), true, nil
}

const nearRows = `WITH cursor AS (SELECT parent,rank FROM rows WHERE document=?1 AND id=?2),
	earlier AS (SELECT r.id,r.rank FROM rows r,cursor c WHERE r.document=?1 AND r.parent IS c.parent AND r.rank<c.rank ORDER BY r.rank DESC LIMIT 12),
	later AS (SELECT r.id,r.rank FROM rows r,cursor c WHERE r.document=?1 AND r.parent IS c.parent AND r.rank>=c.rank ORDER BY r.rank LIMIT 13),
	outline AS (SELECT id,rank,0 AS depth FROM earlier UNION ALL SELECT id,rank,0 FROM later)`

// Number the depth-first traversal before the join. Row 97 signals an incomplete read.
const branchRows = `WITH RECURSIVE branch(id,rank,depth) AS (
	SELECT id,rank,0 FROM rows WHERE document=?1 AND ((?2='' AND parent IS NULL) OR id=?2)
	UNION ALL SELECT r.id,r.rank,o.depth+1 FROM rows r JOIN branch o ON r.parent=o.id
	WHERE r.document=?1 AND o.depth<16 ORDER BY 3 DESC,2 LIMIT 97),
	outline AS (SELECT id,depth,row_number() OVER () AS rank FROM branch)`

// Only text parts are readable. Do not pass storage IDs, styling or raw links.
const outlineText = ` SELECT o.id,o.depth,
	CASE WHEN o.depth=16 THEN EXISTS(SELECT 1 FROM rows child WHERE child.document=?1 AND child.parent=o.id) ELSE 0 END,
	substr(coalesce((SELECT group_concat(p.value->>'text','')
	FROM json_each(r.content) p WHERE p.value->>'type'='text'),''),1,32769)
	FROM outline o JOIN rows r ON o.id=r.id AND r.document=?1 ORDER BY o.rank`

func (a *agentTask) readRows(ctx context.Context, tx *sql.Tx, resource string) (string, error) {
	query, cursor := branchRows+outlineText, a.cursor
	switch resource {
	case "near":
		query = nearRows + outlineText
	case "start":
		cursor = ""
	case "branch":
	default:
		return "", errInvalid
	}
	rows, err := tx.QueryContext(ctx, query, a.run.Document, cursor)
	if err != nil {
		return "", err
	}
	defer rows.Close()
	var out strings.Builder
	var truncated bool
	for n := 0; rows.Next(); n++ {
		if n == 96 {
			truncated = true
			break
		}
		var depth int
		var id, text string
		var deeper bool
		if err := rows.Scan(&id, &depth, &deeper, &text); err != nil {
			return "", err
		}
		truncated = truncated || deeper
		if depth < 0 || depth > 16 {
			return "", errInvalid
		}
		if a.targets != nil {
			if more, err := a.writeRow(&out, id, depth, text); err != nil || !more {
				return out.String(), err
			}
			continue
		}
		out.WriteString(strings.Repeat("  ", depth))
		out.WriteString(text)
		out.WriteByte('\n')
		if out.Len() > readBytes {
			break
		}
	}
	if truncated && a.targets != nil {
		out.WriteString(truncatedRows)
	} else if truncated {
		out.WriteString("[truncated]")
	}
	if out.Len() > readBytes {
		return truncatedRead(out.String()), nil
	}
	return out.String(), rows.Err()
}
