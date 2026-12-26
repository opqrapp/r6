package comments

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
)

// Freeze the visible discussions under the same lock and in the same
// transaction as the shared document. A projection only stores references,
// never a second copy of a body or a workspace-wide event number on the wire.
func Snapshot(ctx context.Context, tx *sql.Tx, alias, document string) error {
	if ok, err := available(ctx, tx); err != nil || !ok {
		return err
	}
	if _, err := tx.ExecContext(ctx, schema); err != nil {
		return err
	}
	_, err := tx.ExecContext(ctx, snapshot, document, alias)
	return err
}

// A deleted root is retained only to anchor its surviving replies. Its
// tombstone follows the redacted root. The last resolution is enough to
// reconstruct the current status. Old edits and deleted replies are omitted.
const snapshot = `
WITH edits AS (
    SELECT json_extract(payload,'$.targetID') AS target,max(seq) AS revision
    FROM comment_events WHERE document=?1 AND json_type(payload,'$.targetID')='text'
    GROUP BY target
), messages AS (
    SELECT e.id,e.thread,e.seq,x.revision,coalesce(json_extract(r.payload,'$.deleted'),0) AS deleted
    FROM comment_events e LEFT JOIN edits x ON x.target=e.id
    LEFT JOIN comment_events r ON r.seq=x.revision
    WHERE e.document=?1 AND json_type(e.payload,'$.body')='text' AND json_type(e.payload,'$.targetID') IS NULL
), live AS (
    SELECT DISTINCT thread FROM messages WHERE deleted=0
), statuses AS (
    SELECT thread,max(seq) AS seq FROM comment_events
    WHERE document=?1 AND json_type(payload,'$.resolved') IS NOT NULL GROUP BY thread
), visible AS (
    SELECT m.seq,m.revision FROM messages m JOIN live USING(thread) WHERE m.deleted=0 OR m.id=m.thread
    UNION ALL
    SELECT m.revision,NULL FROM messages m JOIN live USING(thread) WHERE m.deleted=1 AND m.id=m.thread
    UNION ALL
    SELECT s.seq,NULL FROM statuses s JOIN live USING(thread) JOIN comment_events e ON e.seq=s.seq WHERE e.resolved=1
), row_text AS MATERIALIZED (
    SELECT r.id,coalesce((SELECT group_concat(CASE json_extract(part.value,'$.type')
        WHEN 'style' THEN '' WHEN 'text' THEN json_extract(part.value,'$.text') ELSE char(65532) END,'')
        FROM json_each(r.content) part),'') AS body
    FROM rows r WHERE r.document=?1
)
INSERT INTO projected_comments(workspace,seq,source_seq,replacement_seq,anchor_visible)
SELECT ?2,row_number() OVER(ORDER BY v.seq),v.seq,v.revision,
    CASE WHEN e.id=e.thread THEN NOT EXISTS(
        SELECT 1 FROM json_each(e.payload,'$.anchor.segments') segment
        LEFT JOIN row_text r ON r.id=json_extract(segment.value,'$.rowID')
        WHERE r.id IS NULL OR instr(r.body,json_extract(segment.value,'$.quote'))=0
           OR (instr(r.body,nullif(json_extract(segment.value,'$.prefix')||
                                   json_extract(segment.value,'$.suffix'),''))>0
               AND r6_quote_removed(r.body,segment.value))
    ) END
FROM visible v JOIN comment_events e ON e.seq=v.seq`

const projectedPage = `SELECT c.seq,e.author,e.email,e.created,e.payload,r.payload,c.anchor_visible
    FROM projected_comments c JOIN projections p ON p.id=c.workspace
    JOIN comment_events e ON e.seq=c.source_seq AND e.document=p.document
    LEFT JOIN comment_events r ON r.seq=c.replacement_seq
    WHERE c.workspace=? AND c.seq>? AND c.seq<=?
        AND (c.replacement_seq IS NULL OR (r.author=e.author AND r.document=e.document AND r.thread=e.thread))
    ORDER BY c.seq LIMIT ?`

func (e *Event) applySnapshot(replacement []byte, visible sql.NullBool) error {
	if len(replacement) > 0 {
		var change Post
		if len(replacement) > MaxRequest || json.Unmarshal(replacement, &change) != nil ||
			change.TargetID == nil || *change.TargetID != e.ID || change.DocumentID != e.DocumentID {
			return errors.New("invalid projected comment edit")
		}
		e.Body, e.Mentions = change.Body, change.Mentions
		if change.Deleted != nil && *change.Deleted {
			e.Body, e.Mentions = "삭제된 댓글", nil
		}
	}
	if !visible.Valid {
		return nil
	}
	if e.Anchor == nil {
		return errors.New("missing projected quote")
	}
	// Earlier context may contain private text removed before the invitation.
	// Keep the conversation available even when the quote itself is gone.
	if !visible.Bool {
		e.Anchor.Segments = []Segment{{RowID: e.ThreadID, Start: new(int64), Quote: "이전 인용 비공개"}}
		return nil
	}
	for i := range e.Anchor.Segments {
		e.Anchor.Segments[i].Prefix = ""
		e.Anchor.Segments[i].Suffix = ""
	}
	return nil
}
