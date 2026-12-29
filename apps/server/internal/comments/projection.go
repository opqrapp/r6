package comments

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"slices"
)

func hasAnchorStarts(ctx context.Context, db queryer) (bool, error) {
	var exists bool
	err := db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM pragma_table_info('projected_comments')
		WHERE name='anchor_starts')`).Scan(&exists)
	return exists, err
}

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
	// Older invitations retain their original offsets, even after the next snapshot.
	hasStarts, err := hasAnchorStarts(ctx, tx)
	if err != nil {
		return err
	}
	if !hasStarts {
		if _, err := tx.ExecContext(ctx, "ALTER TABLE projected_comments ADD COLUMN anchor_starts TEXT"); err != nil {
			return err
		}
	}
	_, err = tx.ExecContext(ctx, snapshot, document, alias)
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
), quoted AS (
    SELECT DISTINCT json_extract(segment.value,'$.rowID') AS id
    FROM visible v JOIN comment_events e ON e.seq=v.seq JOIN json_each(e.payload,'$.anchor.segments') segment
    WHERE e.id=e.thread
), row_text AS MATERIALIZED (
    SELECT r.id,coalesce((SELECT group_concat(CASE json_extract(part.value,'$.type')
        WHEN 'style' THEN '' WHEN 'text' THEN json_extract(part.value,'$.text') ELSE char(65532) END,'')
        FROM json_each(r.content) part),'') AS body
    FROM rows r WHERE r.document=?1 AND r.id IN (SELECT id FROM quoted)
), normalized AS MATERIALIZED (
    SELECT id,nullif(r6_quote_nfc(body),body) AS body FROM row_text
), positions AS MATERIALIZED (
    SELECT v.seq,v.revision,CASE WHEN e.id=e.thread THEN (
        SELECT json_group_array(CASE WHEN json_extract(e.payload,'$.anchor.emptyRow')=1
            THEN CASE WHEN r.body='' THEN 0 END
            WHEN r.id IS NOT NULL
            AND instr(coalesce(n.body,r.body),r6_quote_nfc(json_extract(segment.value,'$.quote')))>0
            THEN r6_quote_start(r.body,n.body,segment.value) END ORDER BY segment.key)
        FROM json_each(e.payload,'$.anchor.segments') segment
        LEFT JOIN row_text r ON r.id=json_extract(segment.value,'$.rowID')
        LEFT JOIN normalized n ON n.id=r.id
    ) END AS starts
    FROM visible v JOIN comment_events e ON e.seq=v.seq
)
INSERT INTO projected_comments(workspace,seq,source_seq,replacement_seq,anchor_visible,anchor_starts)
SELECT ?2,row_number() OVER(ORDER BY seq),seq,revision,
    CASE WHEN starts IS NOT NULL THEN NOT EXISTS(SELECT 1 FROM json_each(starts) WHERE value IS NULL) END,starts
FROM positions`

func projectedPage(hasStarts bool) string {
	starts := "NULL"
	if hasStarts {
		starts = "c.anchor_starts"
	}
	return `SELECT c.seq,e.author,e.email,e.created,e.payload,r.payload,c.anchor_visible,` + starts + `
    FROM projected_comments c JOIN projections p ON p.id=c.workspace
    JOIN comment_events e ON e.seq=c.source_seq AND e.document=p.document
    LEFT JOIN comment_events r ON r.seq=c.replacement_seq
    WHERE c.workspace=? AND c.seq>? AND c.seq<=?
        AND (c.replacement_seq IS NULL OR (r.author=e.author AND r.document=e.document AND r.thread=e.thread))
    ORDER BY c.seq LIMIT ?`
}

func (e *Event) applySnapshot(replacement []byte, visible sql.NullBool, offsets []byte) error {
	if len(replacement) > 0 {
		var change Post
		if len(replacement) > MaxRequest || json.Unmarshal(replacement, &change) != nil ||
			change.TargetID == nil || *change.TargetID != e.ID || change.DocumentID != e.DocumentID {
			return errors.New("invalid projected comment edit")
		}
		// An edited mention cannot transfer an assignment to another person.
		if !slices.Equal(e.Mentions, change.Mentions) {
			e.Assignment = false
			if e.Anchor != nil {
				e.Anchor.RowMention = nil
			}
		}
		e.Body, e.Mentions, e.MentionRanges = change.Body, change.Mentions, change.MentionRanges
		e.AgentRevisions = change.AgentRevisions
		e.AgentEdits = false
		if change.Deleted != nil && *change.Deleted {
			e.Body, e.Mentions, e.MentionRanges = "삭제된 댓글", nil, nil
			e.AgentRevisions = nil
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
		e.Anchor.EmptyRow = false
		e.Anchor.RowMention = nil
		e.Anchor.Segments = []Segment{{RowID: e.ThreadID, Start: new(int64), Quote: "이전 인용 비공개"}}
		return nil
	}
	var starts []*int64
	if offsets != nil {
		if len(offsets) > MaxRequest || json.Unmarshal(offsets, &starts) != nil || len(starts) != len(e.Anchor.Segments) {
			return errors.New("invalid projected quote offsets")
		}
	}
	for i := range e.Anchor.Segments {
		if offsets != nil {
			if starts[i] == nil || *starts[i] < 0 || *starts[i] > 64<<20 {
				return errors.New("invalid projected quote offset")
			}
			e.Anchor.Segments[i].Start = starts[i]
		}
		e.Anchor.Segments[i].Prefix = ""
		e.Anchor.Segments[i].Suffix = ""
	}
	// A moved quote or an edited message may no longer match the original tag.
	if e.Anchor.RowMention != nil && !e.validRowMention() {
		e.Anchor.RowMention = nil
	}
	return nil
}
