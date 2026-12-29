package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

type agentSelection struct {
	Ref  string `json:"ref"`
	Text string `json:"text"`
}

// Selection context never includes source IDs, offsets or adjacent text. Only
// the server keeps the original segments for resolving the reviewed change.
func (a *agentTask) prepareEdits(input *agentInput) {
	a.targets = make(map[string]comments.Segment)
	if input.Cursor != "" {
		a.targets["cursor"] = comments.Segment{RowID: input.Cursor}
		a.editableFiles = make(map[string]string)
		return
	}
	for i, segment := range input.SelectionSegments {
		ref := fmt.Sprintf("s%d", i+1)
		a.targets[ref] = segment
		input.SelectedRows = append(input.SelectedRows, agentSelection{ref, segment.Quote})
	}
}

const truncatedRows = "{\"truncated\":true}\n"

// A row becomes addressable only if the complete record fits the read budget.
// JSON lines keep user text containing newlines separate from row references.
func (a *agentTask) writeRow(out *strings.Builder, id string, depth int, text string) (bool, error) {
	ref := ""
	// At most three reads of 96 rows. Reuse aliases across overlapping reads.
	for key, segment := range a.targets {
		if id == segment.RowID {
			ref = key
			break
		}
	}
	if ref == "" {
		ref = fmt.Sprintf("r%d", len(a.targets)) // cursor occupies the first slot.
	}
	line, err := json.Marshal(struct {
		Ref   string `json:"ref"`
		Depth int    `json:"depth"`
		Text  string `json:"text"`
	}{ref, depth, text})
	if err != nil {
		return false, err
	}
	if len(line) > readBytes-out.Len()-len(truncatedRows)-1 {
		out.WriteString(truncatedRows)
		return false, nil
	}
	out.Write(line)
	out.WriteByte('\n')
	a.targets[ref] = comments.Segment{RowID: id}
	return true, nil
}

func (a *agentTask) captureEdits(edits []agents.Edit) error {
	if a.targets == nil || len(a.edits) != 0 || len(edits) == 0 {
		return agents.ErrModel
	}
	created := make(map[string]bool)
	replaced := make(map[string]bool)
	known := func(ref string) bool { return created[ref] || a.targets[ref].RowID != "" }
	for _, e := range edits {
		if e.Kind == "update_file" {
			if a.editableFiles[e.Target] == "" {
				return agents.ErrModel
			}
			continue
		}
		if e.Target != "" && !known(e.Target) || e.RelativeTo != "" && !known(e.RelativeTo) {
			return agents.ErrModel
		}
		// A second search for an already replaced quote could hit a different
		// occurrence outside the selection. Keep each quoted span single-use.
		if e.Kind == "update" && a.targets[e.Target].Quote != "" {
			if replaced[e.Target] {
				return agents.ErrModel
			}
			replaced[e.Target] = true
		}
		if e.Ref != "" {
			if known(e.Ref) {
				return agents.ErrModel
			}
			created[e.Ref] = true
		}
	}
	a.edits = edits
	return nil
}
