package main

import (
	"encoding/json/v2"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

func startEditContext(t *testing.T, h *server, post string) (*agentTask, string) {
	t.Helper()
	post = strings.TrimSuffix(post, "}") + `,"agentEdits":true}`
	expect(t, call(h, "POST", commentsPath, post), 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	r, err := comments.Claim(t.Context(), db, "context")
	if err != nil {
		t.Fatal(err)
	}
	task := &agentTask{db: db, source: ws, run: r, server: h}
	input, err := task.input(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	return task, input
}

func TestSelectedEditContextUsesOnlyQuotedSpans(t *testing.T) {
	h, a := mentionFixture(t)
	post := strings.Replace(agentQuestion(a, false), `"quote":"선택"`,
		`"quote":"선택","suffix":" 바깥말"},{"rowID":"`+uid(21)+`","start":0,"quote":"다른"`, 1)
	task, input := startEditContext(t, h, post)
	if len(task.targets) != 2 || task.targets["s1"].RowID != uid(20) || task.targets["s1"].Suffix != " 바깥말" ||
		task.targets["s2"].RowID != uid(21) || task.links != nil {
		t.Fatal("missing private anchors")
	}
	org, err := h.checkAgent(t.Context(), ws, task.run)
	if err != nil {
		t.Fatal(err)
	}
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		in := modelAgentInput(t, raw)
		if len(in.SelectedRows) != 2 || in.SelectedRows[0] != (agentSelection{"s1", "선택"}) ||
			in.SelectedRows[1] != (agentSelection{"s2", "다른"}) || !strings.Contains(raw, "propose_edits") {
			t.Fatal("missing selection references")
		}
		for _, hidden := range []string{"바깥말", "다른 행", "readme.txt", uid(10), uid(20), uid(21), `"name":"read"`} {
			if strings.Contains(raw, hidden) {
				t.Fatalf("unexpected selection context %q", hidden)
			}
		}
		return `{"choices":[{"message":{"tool_calls":[{"id":"one","type":"function","function":{"name":"propose_edits",` +
			`"arguments":"{\"operations\":[{\"kind\":\"update\",\"target\":\"s1\",\"text\":\"고침\"}]}"}}]}}]}`
	})
	text, err := h.completeAgent(t.Context(), task.run.Requester, org, a.ID, a.Revision, input, task, false)
	if err != nil || text != "" || len(task.edits) != 1 || task.edits[0] != (agents.Edit{Kind: "update", Target: "s1", Text: "고침"}) {
		t.Fatal("missing proposal", text, task.edits, err)
	}
	expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "변경")))), 200)
	if err := task.current(t.Context(), task.db); !errors.Is(err, comments.ErrConflict) {
		t.Fatal("accepted a proposal after concurrent document change", err)
	}
}

func TestHiddenQuoteCannotEnableEditToolFromReply(t *testing.T) {
	h, a := mentionFixture(t)
	guest := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", commentsPath, singleRowQuestion(30, 10, 20, "숨긴 인용", "대화")), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "editor")), 200)
	task, input := startEditContext(t, h, mentionPost(response(32, `"body":"@편집자 정리"`), a))
	if task.targets != nil || task.links != nil || strings.Contains(input, "숨긴 인용") {
		t.Fatal("hidden quote was exposed or editable", input)
	}
}

func TestCursorEditsRequireExposedReferences(t *testing.T) {
	h, a := mentionFixture(t)
	task, input := startEditContext(t, h, agentQuestion(a, true))
	var in agentInput
	if json.Unmarshal([]byte(input), &in) != nil || len(in.Resources) != 4 || len(task.targets) != 1 ||
		task.targets["cursor"].RowID != uid(20) || strings.Contains(input, "바깥말") {
		t.Fatal("unexpected cursor input", input)
	}
	for _, ref := range []string{"r1", "s1", uid(20), uid(21), "n1"} {
		if err := task.captureEdits([]agents.Edit{{Kind: "delete", Target: ref}}); !errors.Is(err, agents.ErrModel) {
			t.Fatal("unexposed target accepted", ref, err)
		}
	}
	for _, index := range []int{0, 2} {
		rows, err := task.read(t.Context(), in.Resources[index].Link)
		if err != nil || !strings.Contains(rows, `"ref":"cursor"`) || !strings.Contains(rows, `"ref":"r1"`) ||
			strings.Contains(rows, uid(20)) || strings.Contains(rows, uid(21)) || len(task.targets) != 2 ||
			task.targets["r1"].RowID != uid(21) {
			t.Fatal("inconsistent references across overlapping sections", rows, err)
		}
	}
	add := agents.Edit{Kind: "insert", Position: "child", RelativeTo: "r1", Ref: "n1", Text: "추가"}
	next := agents.Edit{Kind: "move", Position: "after", RelativeTo: "n1", Target: "cursor"}
	for _, bad := range [][]agents.Edit{{next, add}, {add, add}} {
		if err := task.captureEdits(bad); !errors.Is(err, agents.ErrModel) || task.edits != nil {
			t.Fatal("forward or duplicate reference", err)
		}
	}
	if err := task.captureEdits([]agents.Edit{add, next}); err != nil || len(task.edits) != 2 {
		t.Fatal("lost ordered proposal", err)
	}
}

func TestEditableRowReadBudgetAndEscaping(t *testing.T) {
	task := &agentTask{targets: map[string]comments.Segment{"cursor": {RowID: uid(20)}}}
	var out strings.Builder
	if ok, err := task.writeRow(&out, uid(21), 1, "A\n{\"ref\":\"r9\"}"); err != nil || !ok ||
		strings.Count(out.String(), "\n") != 1 || task.targets["r9"].RowID != "" {
		t.Fatal(out.String(), err)
	}
	ok, err := task.writeRow(&out, uid(22), 0, strings.Repeat("한", readBytes))
	if err != nil || ok || out.Len() > readBytes || len(task.targets) != 2 || !strings.Contains(out.String(), "truncated") {
		t.Fatal("partial row was addressable", err)
	}
}

func TestEditableFileRequiresFullDirectRead(t *testing.T) {
	h, a := mentionFixture(t)
	atLimit := strings.Repeat("x", readBytes-len("본문")) + "본문"
	data := []string{atLimit, "텍스트\x00아님", atLimit + "x"}
	row := line(20, 0, "선택")
	var entries []string
	for i, content := range data {
		id, digest := uid(40+i), checksum(content)
		expect(t, call(h, "PUT", prefix+"/assets/"+digest, content), 204)
		entries = append(entries, fmt.Sprintf(`{"id":%q,"kind":"file","name":"파일%d.txt","asset":%q,"rows":[],"removed":[]}`, id, i, digest))
		row = strings.Replace(row, `]}`, `,{"type":"link","file_id":"`+id+`"}]}`, 1)
	}
	entries = append(entries, document(10, 1, row))
	body := strings.ReplaceAll(withFiles(op(2, entries...), data...), "image/png", "text/plain")
	expect(t, call(h, "POST", changes, body), 200)
	task, input := startEditContext(t, h, agentQuestion(a, true))
	var in agentInput
	if json.Unmarshal([]byte(input), &in) != nil || len(in.Resources) != 7 || len(task.editableFiles) != 0 {
		t.Fatal("unexpected files", input)
	}
	var direct string
	for _, resource := range in.Resources[3:] {
		if resource.Label == "Text file: 파일2.txt" && resource.Editable {
			t.Error("oversized linked file advertised as editable")
		}
		edit := []agents.Edit{{Kind: "update_file", Target: resource.Link, Text: "바꿈"}}
		if err := task.captureEdits(edit); !errors.Is(err, agents.ErrModel) {
			t.Fatal("accepted an unread file", resource, err)
		}
		if _, err := task.read(t.Context(), resource.Link); err != nil {
			t.Fatal(err)
		}
		if resource.Label == "Text file: 파일0.txt" {
			direct = resource.Link
			if !resource.Editable || task.editableFiles[direct] != uid(40) {
				t.Fatal("complete file missing")
			}
		} else if err := task.captureEdits(edit); !errors.Is(err, agents.ErrModel) {
			t.Fatal("accepted an attachment, binary or partial file", resource, err)
		}
	}
	if direct == "" || len(task.editableFiles) != 1 || task.captureEdits([]agents.Edit{{Kind: "update_file", Target: direct, Text: "새 본문"}}) != nil {
		t.Fatal("direct file not editable")
	}
}
