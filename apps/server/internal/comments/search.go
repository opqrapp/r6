package comments

import (
	"context"
	"database/sql"
)

type SearchText struct {
	ID         string `json:"id"`
	DocumentID string `json:"documentID"`
	ThreadID   string `json:"threadID"`
	Body       string `json:"body"`
	RowID      string `json:"rowID,omitzero"`
	Start      *int64 `json:"start,omitzero"`
}

// Use the invitation's replacement until a later edit appears in that same stream.
// A deleted root does not hide its surviving replies. Never return quote context.
func searchText(hasStarts bool) string {
	start := "json_extract(root.payload,'$.anchor.segments[0].start')"
	if hasStarts {
		// Only invitations predating anchor_starts and new posts use the original offset.
		start = "CASE WHEN p.anchor_starts IS NULL THEN " + start + " ELSE json_extract(p.anchor_starts,'$[0]') END"
	}
	return `
WITH visible AS NOT MATERIALIZED (
    SELECT e.seq,e.id,e.document,e.thread,e.author,e.payload,p.replacement_seq
    FROM comment_events e LEFT JOIN projected_comments p ON p.workspace=?1 AND p.source_seq=e.seq
    WHERE ?1='' OR (e.document=?2 AND p.seq IS NOT NULL)
), edits AS (
    SELECT json_extract(payload,'$.targetID') AS target,max(seq) AS revision
    FROM visible WHERE json_extract(payload,'$.targetID')>?3 GROUP BY target
)
SELECT m.id,m.document,m.thread,json_extract(r.payload,'$.body'),
    coalesce(a.id,''),CASE WHEN a.id IS NOT NULL THEN ` + start + ` END
FROM visible m JOIN entries active ON active.id=m.document LEFT JOIN edits x ON x.target=m.id
JOIN comment_events r ON r.seq=coalesce(x.revision,m.replacement_seq,m.seq)
    AND r.author=m.author AND r.document=m.document AND r.thread=m.thread
LEFT JOIN comment_events root ON root.id=m.thread AND root.document=m.document
LEFT JOIN projected_comments p ON p.workspace=?1 AND p.source_seq=root.seq
LEFT JOIN rows a ON a.document=m.document AND a.id=json_extract(root.payload,'$.anchor.segments[0].rowID')
    AND (?1='' OR (p.seq IS NOT NULL AND p.anchor_visible IS NOT 0))
WHERE m.id>?3 AND json_type(m.payload,'$.body')='text' AND json_type(m.payload,'$.targetID') IS NULL
    AND coalesce(json_extract(r.payload,'$.deleted'),0)=0
ORDER BY m.id LIMIT ?4`
}

func Search(ctx context.Context, tx *sql.Tx, projection, document, after string, limit int,
	add func(SearchText) (bool, error)) error {
	if (projection == "") != (document == "") || limit <= 0 {
		return ErrInvalid
	}
	var hasStarts bool
	var err error
	if projection != "" {
		hasStarts, err = hasAnchorStarts(ctx, tx)
		if err != nil {
			return err
		}
	}
	rows, err := tx.QueryContext(ctx, searchText(hasStarts), projection, document, after, limit)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var text SearchText
		if err := rows.Scan(&text.ID, &text.DocumentID, &text.ThreadID, &text.Body, &text.RowID, &text.Start); err != nil {
			return err
		}
		if text.Start == nil || *text.Start < 0 || *text.Start > 64<<20 {
			text.RowID, text.Start = "", nil
		}
		if ok, err := add(text); err != nil || !ok {
			return err
		}
	}
	return rows.Err()
}
