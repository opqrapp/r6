package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"slices"
	"strings"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

func planAgentRows(ctx context.Context, tx *sql.Tx, document string, targets map[string]comments.Segment,
	edits []agents.Edit) ([]row, []string, string, error) {
	o, err := readAgentOutline(ctx, tx, document, targets, edits)
	if err != nil {
		return nil, nil, "", err
	}
	var summary strings.Builder
	for _, edit := range edits {
		if err := ctx.Err(); err != nil {
			return nil, nil, "", err
		}
		detail, err := o.edit(edit)
		if err != nil {
			return nil, nil, "", err
		}
		summary.WriteString(detail)
		summary.WriteByte('\n')
		if summary.Len() > comments.MaxPreview {
			return nil, nil, "", errTooLarge
		}
	}
	rows := make([]row, 0, len(o.changed))
	for _, node := range o.changed {
		if o.nodes[node.ID] != nil {
			rows = append(rows, node.row)
		}
	}
	if len(o.nodes) == 0 {
		// Deleting the last branch leaves a fresh, editable blank line.
		rows, err = agentDocumentRows("")
		if err != nil {
			return nil, nil, "", err
		}
		summary.WriteString("문서에 빈 행 한 개를 남깁니다.\n")
	}
	if len(o.nodes) > maxRows || summary.Len() > comments.MaxPreview {
		return nil, nil, "", errTooLarge
	}
	return rows, o.removed, strings.TrimSuffix(summary.String(), "\n"), nil
}

func (o *agentOutline) mark(node *plannedRow) {
	if !node.changed {
		node.changed = true
		o.changed = append(o.changed, node)
	}
}

func (o *agentOutline) edit(e agents.Edit) (string, error) {
	if e.Kind == "insert" {
		if _, used := o.targets[e.Ref]; used || strings.TrimSpace(e.Text) == "" {
			return "", errInvalid
		}
		id, err := newAgentID()
		if err != nil {
			return "", err
		}
		content, err := agentPlainContent(e.Text)
		if err != nil {
			return "", err
		}
		node := &plannedRow{row: row{ID: id, Content: content}, created: true}
		where, err := o.place(node, e, nil)
		if err != nil {
			return "", err
		}
		if e.Ref != "" {
			o.targets[e.Ref] = comments.Segment{RowID: id}
		}
		return fmt.Sprintf("행 추가 · %s에 %q", where, e.Text), nil
	}
	node, body, err := o.resolve(e.Target)
	if err != nil {
		return "", err
	}
	path, err := o.path(node)
	if err != nil {
		return "", err
	}
	if e.Kind == "update" {
		delta, err := body.replace(&node.row, o.targets[e.Target], e.Text)
		if err != nil {
			return "", err
		}
		o.mark(node)
		return fmt.Sprintf("행 수정 · %s행 %s", path, delta), nil
	}
	branch := []*plannedRow{node}
	for i := 0; i < len(branch); i++ {
		branch = append(branch, o.children[branch[i].ID]...)
		if len(branch) > len(o.nodes) {
			return "", errConflict
		}
	}
	label := fmt.Sprintf("%s행 %s (하위 %d행 포함 총 %d행)", path, body.label(), len(branch)-1, len(branch))
	switch e.Kind {
	case "delete":
		if err := o.detach(node); err != nil {
			return "", err
		}
		for _, child := range branch {
			delete(o.nodes, child.ID)
			delete(o.children, child.ID)
			if !child.created {
				o.removed = append(o.removed, child.ID)
			}
		}
		return "가지 삭제 · " + label, nil
	case "move":
		where, err := o.place(node, e, branch)
		if err != nil {
			return "", err
		}
		return "가지 이동 · " + label + " → " + where, nil
	default:
		return "", errInvalid
	}
}

func (o *agentOutline) detach(node *plannedRow) error {
	parent := node.parentID()
	items := o.children[parent]
	i := slices.Index(items, node)
	if i < 0 {
		return errConflict
	}
	o.children[parent] = slices.Delete(items, i, i+1)
	return nil
}

func (o *agentOutline) place(node *plannedRow, e agents.Edit, branch []*plannedRow) (string, error) {
	anchor, body, err := o.resolve(e.RelativeTo)
	if err != nil {
		return "", err
	}
	if slices.Contains(branch, anchor) {
		return "", errConflict
	}
	path, err := o.path(anchor)
	if err != nil {
		return "", err
	}
	where := path + "행 " + body.label()
	if branch != nil {
		if err := o.detach(node); err != nil {
			return "", err
		}
	}
	parent := anchor.parentID()
	index := slices.Index(o.children[parent], anchor)
	if index < 0 {
		return "", errConflict
	}
	switch e.Position {
	case "before":
		where += " 앞"
	case "after":
		where += " 뒤"
		index++
	case "child":
		where += "의 마지막 하위 행"
		parent = anchor.ID
		index = len(o.children[parent])
	default:
		return "", errInvalid
	}
	items := o.children[parent]
	var left, right string
	var ok bool
	if index > 0 {
		if left, ok = items[index-1].orderKey(); !ok {
			return "", errInvalid
		}
	}
	if index < len(items) {
		if right, ok = items[index].orderKey(); !ok {
			return "", errInvalid
		}
	}
	prefix, err := agentKeyPrefix(left, right)
	if err != nil {
		return "", err
	}
	node.Rank, err = json.Marshal(prefix + "8")
	if err != nil {
		return "", err
	}
	node.Parent = nil
	if parent != "" {
		node.Parent = &parent
	}
	o.children[parent] = slices.Insert(items, index, node)
	o.nodes[node.ID] = node
	o.mark(node)
	return where, nil
}
