package main

import (
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"slices"
	"strings"
	"testing"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

func outlineForPlan(t *testing.T) (*agentTask, *sql.Tx) {
	t.Helper()
	task, tx := agentRows(t)
	task.targets = map[string]comments.Segment{
		"cursor": {RowID: uid(20)}, "r1": {RowID: uid(21)}, "r2": {RowID: uid(22)}, "r3": {RowID: uid(23)},
	}
	if _, err := tx.Exec("INSERT INTO entries(id,kind,name,version) VALUES(?,'document','개요',?)",
		task.run.Document, uid(1)); err != nil {
		t.Fatal(err)
	}
	for _, item := range []struct {
		id, parent int
		rank, text string
	}{
		{20, 0, "8", "기존"},
		{21, 20, "8", "보존"},
		{22, 20, "c", "삭제될 자식"},
		{23, 0, "801", "다음"},
		{24, 21, "8", "손자"},
	} {
		var parent any
		if item.parent != 0 {
			parent = uid(item.parent)
		}
		content, err := agentPlainContent(item.text)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := tx.Exec("INSERT INTO rows(id,document,parent,rank,content) VALUES(?,?,?,?,?)",
			uid(item.id), task.run.Document, parent, item.rank, string(content)); err != nil {
			t.Fatal(err)
		}
	}
	return task, tx
}

func TestPlanAgentRowBatch(t *testing.T) {
	task, tx := outlineForPlan(t)
	ctx := t.Context()
	rows, removed, preview, err := planAgentRows(ctx, tx, task.run.Document, task.targets, []agents.Edit{
		{Kind: "insert", Position: "after", RelativeTo: "cursor", Ref: "n1", Text: "정리"},
		{Kind: "insert", Position: "child", RelativeTo: "n1", Ref: "n2", Text: "끝"},
		{Kind: "move", Target: "r1", Position: "before", RelativeTo: "n2"},
		{Kind: "update", Target: "r1", Text: "보존함"},
		{Kind: "delete", Target: "cursor"},
		{Kind: "insert", Position: "child", RelativeTo: "n1", Text: "마지막"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) != 4 || !slices.Equal(removed, []string{uid(20), uid(22)}) || len(task.targets) != 4 {
		t.Fatal(rows, removed, task.targets)
	}
	for _, expected := range []string{"행 추가", "행 수정", "가지 이동", "가지 삭제", "기존", "하위 1행 포함 총 2행", "보존함"} {
		if !strings.Contains(preview, expected) {
			t.Errorf("missing %q in %q", expected, preview)
		}
	}
	task.targets = nil
	if got, err := task.readRows(ctx, tx, "start"); err != nil || got != "기존\n  보존\n    손자\n  삭제될 자식\n다음\n" {
		t.Fatal("preview mutated stored rows", got, err)
	}
	c := change{ID: task.run.Document, Kind: "document", Name: "개요", Rows: rows, Removed: removed}
	if err := c.saveRows(ctx, tx, nil, nil); err != nil {
		t.Fatal(err)
	}
	if got, err := task.readRows(ctx, tx, "start"); err != nil || got != "정리\n  보존함\n    손자\n  끝\n  마지막\n다음\n" {
		t.Fatal(got, err)
	}
}

func TestPlanAgentDeleteAll(t *testing.T) {
	task, tx := outlineForPlan(t)
	ctx := t.Context()
	rows, removed, preview, err := planAgentRows(ctx, tx, task.run.Document, task.targets, []agents.Edit{
		{Kind: "delete", Target: "cursor"}, {Kind: "delete", Target: "r3"},
	})
	if err != nil || len(rows) != 1 || len(removed) != 5 || !strings.Contains(preview, "빈 행 한 개") {
		t.Fatal(rows, removed, preview, err)
	}
	if slices.Contains(removed, rows[0].ID) || rows[0].Parent != nil {
		t.Fatal("blank line reused a deleted identity", rows)
	}
	if err := (change{ID: task.run.Document, Rows: rows, Removed: removed}).saveRows(ctx, tx, nil, nil); err != nil {
		t.Fatal(err)
	}
	task.targets = nil
	if got, err := task.readRows(ctx, tx, "start"); err != nil || got != "\n" {
		t.Fatal(got, err)
	}
}

func TestPlanAgentRefusesUnsafeRows(t *testing.T) {
	task, tx := outlineForPlan(t)
	task.targets["gone"] = comments.Segment{RowID: uid(99)}
	task.targets["stale"] = comments.Segment{RowID: uid(20), Quote: "없어진 말", Start: new(int64)}
	for name, edits := range map[string][]agents.Edit{
		"self":                {{Kind: "move", Target: "cursor", Position: "after", RelativeTo: "cursor"}},
		"cycle":               {{Kind: "move", Target: "cursor", Position: "child", RelativeTo: "r1"}},
		"missing row":         {{Kind: "update", Target: "gone", Text: "수정"}},
		"raw id":              {{Kind: "delete", Target: uid(20)}},
		"stale deletion":      {{Kind: "delete", Target: "stale"}},
		"stale reference":     {{Kind: "insert", Position: "child", RelativeTo: "stale", Text: "수정"}},
		"invalid text":        {{Kind: "insert", Position: "child", RelativeTo: "r1", Text: "둘\n셋"}},
		"removed reference":   {{Kind: "delete", Target: "cursor"}, {Kind: "update", Target: "r1", Text: "수정"}},
		"duplicate reference": {{Kind: "insert", Position: "after", RelativeTo: "cursor", Ref: "r1", Text: "추가"}},
		"preview budget":      {{Kind: "insert", Position: "before", RelativeTo: "cursor", Text: strings.Repeat("\t", 33<<10) + "끝"}},
	} {
		t.Run(name, func(t *testing.T) {
			rows, removed, preview, err := planAgentRows(t.Context(), tx, task.run.Document, task.targets, edits)
			if err == nil || rows != nil || removed != nil || preview != "" {
				t.Fatalf("unexpected partial plan %v %v %q %v", rows, removed, preview, err)
			}
		})
	}
}

func TestAgentRowKeyGaps(t *testing.T) {
	for _, pair := range [][2]string{
		{"", ""}, {"", "1"}, {"", "00000000001"}, {"f", ""}, {"fffffffff", ""},
		{"8", "801"}, {"aa", "ab"}, {"8ffffffffffffffff", "9"}, {"8000000008", "8000000018"},
	} {
		left, right := pair[0], pair[1]
		prefix, err := agentKeyPrefix(left, right)
		if err != nil {
			t.Fatal(pair, err)
		}
		raw, err := json.Marshal(prefix + "8")
		if err != nil {
			t.Fatal(err)
		}
		if key, ok := (row{Rank: raw}).orderKey(); !ok || key <= left || right != "" && key >= right {
			t.Error("invalid rank between", left, right, key)
		}
	}
	for _, pair := range [][2]string{{"8", "8"}, {"9", "8"}, {"", strings.Repeat("0", 511) + "1"}} {
		if _, err := agentKeyPrefix(pair[0], pair[1]); err == nil {
			t.Error("accepted exhausted or inverted gap", pair)
		}
	}
}

func TestAgentOutlineOnlyLoadsRequestedBodies(t *testing.T) {
	task, tx := outlineForPlan(t)
	edits := []agents.Edit{{Kind: "move", Target: "r1", Position: "child", RelativeTo: "r3"}}
	o, err := readAgentOutline(t.Context(), tx, task.run.Document, task.targets, edits)
	if err != nil {
		t.Fatal(err)
	}
	if len(o.nodes) != 5 || len(o.nodes[uid(21)].Content) == 0 || len(o.nodes[uid(23)].Content) == 0 ||
		o.nodes[uid(20)].Content != nil || o.nodes[uid(24)].Content != nil {
		t.Fatal("expected the full parent/order index but only two text bodies")
	}
	if _, err := tx.Exec("UPDATE rows SET rank='0' WHERE id=?", uid(20)); err != nil {
		t.Fatal(err)
	}
	edits[0].Position = "before"
	if _, _, _, err := planAgentRows(t.Context(), tx, task.run.Document, task.targets, edits); err == nil {
		t.Fatal("invalid neighboring rank ignored")
	}
}

func TestAgentMovePreservesAttachmentAndTextIDs(t *testing.T) {
	task, tx := outlineForPlan(t)
	ctx := t.Context()
	digest := checksum("files")
	content := `[{"type":"text","text":"보존","marks":1},{"type":"file","asset_id":"` + digest + `","name":"자료.txt"}]`
	const ids = `[{"prefix":"8","start":100,"count":3}]`
	if _, err := tx.Exec("INSERT INTO assets(hash,size,format) VALUES(?,5,'text/plain')", digest); err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec("UPDATE rows SET content=?,crdt=? WHERE id=?", content, ids, uid(21)); err != nil {
		t.Fatal(err)
	}
	rows, removed, _, err := planAgentRows(ctx, tx, task.run.Document, task.targets,
		[]agents.Edit{{Kind: "move", Target: "r1", Position: "child", RelativeTo: "r3"}})
	if err != nil || len(rows) != 1 || len(removed) != 0 || rows[0].ID != uid(21) || rows[0].Parent == nil ||
		*rows[0].Parent != uid(23) || string(rows[0].Content) != content || string(rows[0].CRDT) != ids {
		t.Fatal("moving a branch changed its body or IDs", rows, removed, err)
	}
	doc := change{Kind: "document", ID: task.run.Document, Rows: rows, Removed: removed}
	op := operation{Changes: []change{doc}}
	if err := op.agentAssets(ctx, tx, nil); err != nil || len(op.Assets) != 1 || op.Assets[0].Hash != digest {
		t.Fatal("missing sync asset", op.Assets, err)
	}
	if err := doc.saveRows(ctx, tx, map[string]bool{digest: false}, nil); err != nil {
		t.Fatal(err)
	}
}

func TestAgentDeletePreviewDistinguishesDeepBranches(t *testing.T) {
	task, tx := outlineForPlan(t)
	for root, ref := range []string{"cursor", "r3"} {
		parent := task.targets[ref].RowID
		for depth := range 16 {
			id := uid(100 + root*16 + depth)
			if _, err := tx.Exec(`INSERT INTO rows(id,document,parent,rank,content)
				VALUES(?,?,?,'1','[{"type":"text","text":"편집"}]')`, id, task.run.Document, parent); err != nil {
				t.Fatal(err)
			}
			parent = id
		}
		task.targets["leaf"] = comments.Segment{RowID: parent}
		_, removed, preview, err := planAgentRows(t.Context(), tx, task.run.Document, task.targets,
			[]agents.Edit{{Kind: "delete", Target: "leaf"}})
		want := fmt.Sprintf("가지 삭제 · %d%s행", root+1, strings.Repeat(".1", 16))
		if err != nil || !slices.Equal(removed, []string{parent}) || !strings.HasPrefix(preview, want) {
			t.Errorf("wanted %q for %s, got %q %v %v", want, parent, preview, removed, err)
		}
	}
}
