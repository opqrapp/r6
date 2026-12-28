package comments

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"slices"
	"strings"
	"unicode/utf8"
)

type Message struct {
	Author string `json:"author"`
	Body   string `json:"body"`
}

type Discussion struct {
	Selection         string    `json:"selection,omitempty"`
	History           []Message `json:"history"`
	Request           string    `json:"request"`
	Cursor            string    `json:"-"`
	AgentEdits        bool      `json:"-"`
	SelectionSegments []Segment `json:"-"`
}

// Read only the initiating message and live text in this thread. Never reveal
// surrounding anchor context, old edits, or quotes hidden from a document guest.
func (r Run) Discussion(ctx context.Context, tx *sql.Tx) (Discussion, error) {
	var d Discussion
	var raw []byte
	var hidden bool
	err := tx.QueryRowContext(ctx, `SELECT root.payload,json_extract(m.payload,'$.body'),
		coalesce(json_extract(m.payload,'$.agentEdits'),0),
		EXISTS(SELECT 1 FROM projected_comments p WHERE p.source_seq=root.seq AND p.anchor_visible=0)
		FROM agent_runs j JOIN comment_events m ON m.id=j.message
		JOIN comment_events root ON root.id=j.thread
		WHERE j.id=? AND j.status='running' AND root.document=j.document AND m.thread=root.id`, r.ID).Scan(&raw, &d.Request, &d.AgentEdits, &hidden)
	if err != nil {
		return d, err
	}
	var root Post
	if err := json.Unmarshal(raw, &root); err != nil || root.Anchor == nil || len(root.Anchor.Segments) == 0 {
		return d, ErrInvalid
	}
	d.AgentEdits = d.AgentEdits && !hidden
	if root.Anchor.WithoutSelection {
		d.Cursor = root.Anchor.Segments[0].RowID
	} else if d.AgentEdits {
		d.SelectionSegments = root.Anchor.Segments
	} else if !hidden {
		var selections []string
		for _, segment := range root.Anchor.Segments {
			selections = append(selections, segment.Quote)
		}
		d.Selection = strings.Join(selections, "\n")
	}
	rows, err := tx.QueryContext(ctx, `WITH edits AS (
		SELECT json_extract(payload,'$.targetID') AS target,max(seq) AS revision FROM comment_events
		WHERE thread=?1 AND json_type(payload,'$.targetID')='text' GROUP BY target
	)
	SELECT m.author,json_extract(v.payload,'$.body'),m.author=?3,
		coalesce(json_extract(m.payload,'$.isAgent'),0),m.email
	FROM comment_events m LEFT JOIN edits x ON x.target=m.id
	JOIN comment_events v ON v.seq=coalesce(x.revision,m.seq)
	WHERE m.thread=?1 AND v.seq<(SELECT seq FROM comment_events WHERE id=?2) AND m.document=?4 AND json_type(m.payload,'$.targetID') IS NULL
	AND json_type(v.payload,'$.body')='text' ORDER BY m.seq DESC LIMIT 16`, r.Thread, r.MessageID, r.Requester, r.Document)
	if err != nil {
		return d, err
	}
	defer rows.Close()
	remaining := 32 << 10
	people := map[string]string{}
	for remaining > 0 && rows.Next() {
		var id, body, name string
		var requester, agent bool
		if err = rows.Scan(&id, &body, &requester, &agent, &name); err != nil {
			return d, err
		}
		if agent {
			people[id] = "AI " + name
		} else if requester {
			people[id] = "requester"
		} else if people[id] == "" {
			// No account identifiers or email addresses in the model request.
			people[id] = "member " + string(rune('A'+len(people)))
		}
		if len(body) > remaining {
			for !utf8.RuneStart(body[remaining]) {
				remaining--
			}
			if remaining == 0 {
				break
			}
			body = body[:remaining]
		}
		d.History = append(d.History, Message{people[id], body})
		remaining -= len(body)
	}
	slices.Reverse(d.History)
	return d, rows.Err()
}
