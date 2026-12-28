package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

const (
	searchPageSize  = 1000
	searchPageBytes = 1 << 20
)

type searchPart struct {
	Type    string  `json:"type"`
	Text    *string `json:"text,omitzero"`
	Name    *string `json:"name,omitzero"`
	Caption *string `json:"caption,omitzero"`
}

type searchRow struct {
	ID         string       `json:"id"`
	DocumentID string       `json:"documentID"`
	Parent     *string      `json:"parent,omitzero"`
	Previous   *string      `json:"previous,omitzero"`
	Content    []searchPart `json:"content"`
}

type searchPage struct {
	Workspace  string                `json:"workspace"`
	Seq        int64                 `json:"seq"`
	CommentSeq int64                 `json:"commentSeq"`
	Entries    []treeEntry           `json:"entries"`
	Rows       []searchRow           `json:"rows"`
	Comments   []comments.SearchText `json:"comments"`
	NextCursor string                `json:"nextCursor,omitempty"`

	bytes int
	last  string
}

type searchCursor struct {
	seq, commentSeq int64
	kind, id        string
}

func parseSearchCursor(raw string) (searchCursor, error) {
	var c searchCursor
	if raw == "" {
		return c, nil
	}
	if len(raw) > 256 {
		return c, errInvalid
	}
	q, err := url.ParseQuery(raw)
	if err != nil {
		return c, errInvalid
	}
	var seq, commentSeq string
	switch {
	case len(q) == 2 && len(q["seq"]) == 1 && len(q["commentSeq"]) == 1:
		seq, commentSeq = q.Get("seq"), q.Get("commentSeq")
	case len(q) == 1 && len(q["after"]) == 1:
		fields := strings.SplitN(q.Get("after"), ".", 4)
		if len(fields) != 4 || !uuid.MatchString(fields[3]) {
			return c, errInvalid
		}
		seq, commentSeq, c.kind, c.id = fields[0], fields[1], fields[2], fields[3]
		if c.kind != "entries" && c.kind != "rows" && c.kind != "comments" {
			return c, errInvalid
		}
	default:
		return c, errInvalid
	}
	c.seq, err = strconv.ParseInt(seq, 10, 64)
	if err != nil || c.seq < 0 || strconv.FormatInt(c.seq, 10) != seq {
		return c, errInvalid
	}
	c.commentSeq, err = strconv.ParseInt(commentSeq, 10, 64)
	if err != nil || c.commentSeq < 0 || strconv.FormatInt(c.commentSeq, 10) != commentSeq {
		return c, errInvalid
	}
	return c, nil
}

func (s *server) searchText(w http.ResponseWriter, r *http.Request) {
	cursor, err := parseSearchCursor(r.URL.RawQuery)
	if err != nil {
		fault(w, err)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !ws.Published {
		fault(w, sql.ErrNoRows)
		return
	}
	page := searchPage{Workspace: ws.ID}
	if err := page.load(r.Context(), filepath.Join(s.root, ws.SourceID), ws, cursor); err != nil {
		readFault(w, r, err)
		return
	}
	if !s.recheck(w, r) {
		return
	}
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	writeJSON(w, http.StatusOK, page)
}

// One SQLite snapshot per page. Only the invitation's own sequence numbers
// may leave a document grant, even as part of a continuation cursor.
func (p *searchPage) load(ctx context.Context, dir string, ws catalog.Workspace, cursor searchCursor) error {
	db, err := existingDB(ctx, dir)
	if err != nil {
		return err
	}
	defer db.Close()
	tx, err := db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var projection string
	if ws.DocumentID != "" {
		projection = ws.ID
		p.Seq, err = latestProjection(ctx, tx, projection)
	} else {
		err = tx.QueryRowContext(ctx, "SELECT max(seq) FROM events").Scan(&p.Seq)
	}
	if err != nil {
		return err
	}
	p.CommentSeq, err = comments.Latest(ctx, tx, projection)
	if err != nil {
		return err
	}
	same := cursor.seq == p.Seq && cursor.commentSeq == p.CommentSeq
	if cursor.kind == "" && same {
		return nil
	}
	if cursor.kind != "" && !same {
		return errConflict
	}

	switch cursor.kind {
	case "", "entries":
		if err := p.entries(ctx, tx, ws.DocumentID, cursor.id); err != nil || p.NextCursor != "" {
			return err
		}
		cursor.id = ""
		fallthrough
	case "rows":
		if err := p.rows(ctx, tx, ws.DocumentID, cursor.id); err != nil || p.NextCursor != "" {
			return err
		}
		cursor.id = ""
		fallthrough
	case "comments":
		if p.CommentSeq > 0 {
			return comments.Search(ctx, tx, projection, ws.DocumentID, cursor.id, searchPageSize+1,
				func(text comments.SearchText) (bool, error) {
					return addSearchText(p, &p.Comments, "comments", text.ID, text)
				})
		}
	}
	return nil
}

// Keep each source intact so matching across adjacent text parts and UTF-16
// offsets are independent of pagination. A single large record gets its own page.
func addSearchText[T any](p *searchPage, items *[]T, kind, id string, item T) (bool, error) {
	raw, err := json.Marshal(item)
	if err != nil {
		return false, err
	}
	if len(raw) > maxPayload {
		return false, errTooLarge
	}
	if p.last != "" && (len(p.Entries)+len(p.Rows)+len(p.Comments) >= searchPageSize ||
		len(raw) > searchPageBytes-p.bytes) {
		p.NextCursor = fmt.Sprintf("%d.%d.%s", p.Seq, p.CommentSeq, p.last)
		return false, nil
	}
	*items = append(*items, item)
	p.bytes += len(raw)
	p.last = kind + "." + id
	return true, nil
}

func (p *searchPage) entries(ctx context.Context, tx *sql.Tx, document, after string) error {
	rows, err := tx.QueryContext(ctx, `SELECT id,kind,CASE WHEN ?1='' THEN parent END,name
		FROM entries WHERE (?1='' OR id=?1) AND id>?2 ORDER BY id LIMIT ?3`, document, after, searchPageSize+1)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var entry treeEntry
		if err := rows.Scan(&entry.ID, &entry.Kind, &entry.Parent, &entry.Name); err != nil {
			return err
		}
		if ok, err := addSearchText(p, &p.Entries, "entries", entry.ID, entry); err != nil || !ok {
			return err
		}
	}
	return rows.Err()
}

func (p *searchPage) rows(ctx context.Context, tx *sql.Tx, document, after string) error {
	// Seek the preceding sibling in row_order independently of the page's ID cursor.
	rows, err := tx.QueryContext(ctx, `SELECT r.id,r.document,parent.id,
		(SELECT s.id FROM rows s
		 WHERE s.document=r.document AND s.parent IS r.parent AND s.rank<r.rank
		 ORDER BY s.rank DESC LIMIT 1),r.content
		FROM rows r LEFT JOIN rows parent ON parent.id=r.parent AND parent.document=r.document
		WHERE (?1='' OR r.document=?1) AND r.id>?2 ORDER BY r.id LIMIT ?3`, document, after, searchPageSize+1)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var row searchRow
		var content []byte
		if err := rows.Scan(&row.ID, &row.DocumentID, &row.Parent, &row.Previous, &content); err != nil {
			return err
		}
		if len(content) > maxPayload {
			return errTooLarge
		}
		if err := json.Unmarshal(content, &row.Content); err != nil {
			return err
		}
		if len(row.Content) > 0 && row.Content[0].Type == "style" {
			row.Content = row.Content[1:]
		}
		// Legacy text parts can carry labels that only attachments display.
		for i := range row.Content {
			if row.Content[i].Type == "text" {
				row.Content[i].Name, row.Content[i].Caption = nil, nil
			}
		}
		if ok, err := addSearchText(p, &p.Rows, "rows", row.ID, row); err != nil || !ok {
			return err
		}
	}
	return rows.Err()
}
