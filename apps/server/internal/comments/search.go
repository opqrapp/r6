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
}

// Use the invitation's replacement until a later edit appears in that same stream.
// A deleted root does not hide its surviving replies. Never return quote context.
const searchText = `
WITH visible AS NOT MATERIALIZED (
    SELECT e.seq,e.id,e.document,e.thread,e.author,e.payload,p.replacement_seq
    FROM comment_events e LEFT JOIN projected_comments p ON p.workspace=?1 AND p.source_seq=e.seq
    WHERE ?1='' OR (e.document=?2 AND p.seq IS NOT NULL)
), edits AS (
    SELECT json_extract(payload,'$.targetID') AS target,max(seq) AS revision
    FROM visible WHERE json_extract(payload,'$.targetID')>?3 GROUP BY target
)
SELECT m.id,m.document,m.thread,json_extract(r.payload,'$.body')
FROM visible m LEFT JOIN edits x ON x.target=m.id
JOIN comment_events r ON r.seq=coalesce(x.revision,m.replacement_seq,m.seq)
    AND r.author=m.author AND r.document=m.document AND r.thread=m.thread
WHERE m.id>?3 AND json_type(m.payload,'$.body')='text' AND json_type(m.payload,'$.targetID') IS NULL
    AND coalesce(json_extract(r.payload,'$.deleted'),0)=0
ORDER BY m.id LIMIT ?4`

func Search(ctx context.Context, tx *sql.Tx, projection, document, after string, limit int,
	add func(SearchText) (bool, error)) error {
	if (projection == "") != (document == "") || limit <= 0 {
		return ErrInvalid
	}
	rows, err := tx.QueryContext(ctx, searchText, projection, document, after, limit)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var text SearchText
		if err := rows.Scan(&text.ID, &text.DocumentID, &text.ThreadID, &text.Body); err != nil {
			return err
		}
		if ok, err := add(text); err != nil || !ok {
			return err
		}
	}
	return rows.Err()
}
