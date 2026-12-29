package main

import (
	"encoding/json/v2"
	"fmt"
	"reflect"
	"strings"
	"testing"
	"unicode/utf8"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

func TestAgentSelectionRetainsRichContentAndIDs(t *testing.T) {
	task, tx := outlineForPlan(t)
	const format = `[{"type":"style","style":9},{"type":"text","text":"앞👩‍💻"},
		{"type":"link","file_id":%q},{"type":"text","text":%q,"marks":3,"href":"https://example.org"},
		{"type":"text","text":" 마감"}]`
	const runs = `[{"prefix":"3","start":20,"count":4},{"prefix":"81","start":0,"count":5},{"prefix":"e","start":50,"count":3}]`
	content := fmt.Sprintf(format, uid(30), "한글")
	if _, err := tx.Exec("UPDATE rows SET content=?,crdt=? WHERE id=?", content, runs, uid(20)); err != nil {
		t.Fatal(err)
	}
	start := int64(7) // UTF-16 includes a joined emoji and a file link.
	selection := comments.Segment{RowID: uid(20), Start: &start, Quote: "한글", Prefix: "앞👩‍💻\ufffc", Suffix: " 마감"}
	rows, _, preview, err := planAgentRows(t.Context(), tx, task.run.Document, map[string]comments.Segment{"s1": selection},
		[]agents.Edit{{Kind: "update", Target: "s1", Text: "일정"}})
	if err != nil || len(rows) != 1 || strings.Contains(preview, "마감") || !strings.Contains(preview, "일정") {
		t.Fatal(rows, preview, err)
	}
	var got, want []part
	if !rows[0].valid(nil, map[string]bool{uid(30): true}) || json.Unmarshal(rows[0].Content, &got) != nil ||
		json.Unmarshal([]byte(fmt.Sprintf(format, uid(30), "일정")), &want) != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("lost rich text %s or invalid identifiers %s", rows[0].Content, rows[0].CRDT)
	}
	var spans []agentSpan
	if json.Unmarshal(rows[0].CRDT, &spans) != nil || len(spans) != 4 || spans[0] != (agentSpan{"3", 20, 4}) ||
		spans[1] != (agentSpan{"81", 0, 1}) || spans[2].Count != 2 || spans[3] != (agentSpan{"e", 50, 3}) {
		t.Fatalf("lost old scalar IDs %s", rows[0].CRDT)
	}
}

func TestAgentPreservesAttachmentsAndFormatting(t *testing.T) {
	hash := strings.Repeat("b", 64)
	content := fmt.Sprintf(`[{"type":"text","text":"먼저 "},{"type":"image","asset_id":%q,"name":"원본"},
		{"type":"text","text":"답변","marks":1}]`, hash)
	r := row{ID: uid(20), Content: []byte(content)}
	body, err := readAgentRow(r, false)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := body.replace(&r, comments.Segment{}, "먼저 대답"); err != nil {
		t.Fatal(err)
	}
	if !r.valid(map[string]bool{hash: false}, nil) || !strings.Contains(string(r.Content), `"marks":1`) ||
		!strings.Contains(string(r.Content), hash) || !strings.Contains(string(r.Content), "대답") {
		t.Fatal(string(r.Content), string(r.CRDT))
	}
	for _, segment := range []comments.Segment{
		{}, {Quote: "\ufffc", Start: new(int64), Prefix: "먼저 ", Suffix: "대답"},
	} {
		body, err = readAgentRow(r, segment.Quote != "")
		if err != nil {
			t.Fatal(err)
		}
		if _, err := body.replace(&r, segment, "전체"); err == nil {
			t.Fatal("replaced distinct formatting or removed an embedded image")
		}
	}
}

func TestAgentTextEditsPreserveMatchingScalars(t *testing.T) {
	for _, tc := range [][2]string{
		{"", "제목"}, {"제목", "빈칸"}, {"짧게", "더 짧게"}, {"ABC", "ABCD"}, {"ABCD", "ABC"}, {"A가B", "A가B"},
		{"점심 🍱 준비", "점심 🍱 계획 준비"}, {"👋🏿👋🏿", "👋🏻👋🏿"}, {"abcabc", "accabc"}, {"a\tbc", "abc"},
	} {
		old, replacement := tc[0], tc[1]
		content, err := agentPlainContent(old)
		if err != nil {
			t.Fatal(err)
		}
		r := row{ID: uid(20), Content: content}
		body, err := readAgentRow(r, false)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = body.replace(&r, comments.Segment{}, replacement); err != nil {
			t.Fatal(tc, err)
		}
		updated, err := readAgentRow(r, false)
		if err != nil || updated.text != replacement || !r.valid(nil, nil) {
			t.Fatal(tc, err, string(r.Content), string(r.CRDT))
		}
		var spans []agentSpan
		if err := json.Unmarshal(r.CRDT, &spans); err != nil {
			t.Fatal(err)
		}
		start, end, _ := agentTextDelta(old, replacement)
		want := utf8.RuneCountInString(old[:start]) + utf8.RuneCountInString(old[end:])
		var retained int64
		for _, span := range spans {
			if span.Prefix == "8" {
				retained += span.Count
			}
		}
		if retained != int64(want) {
			t.Errorf("%v retained %d original IDs, want %d", tc, retained, want)
		}
	}
}

func TestAgentInsertsIntoSelectedFormat(t *testing.T) {
	r := row{ID: uid(20), Content: []byte(`[{"type":"text","text":"앞 "},{"type":"text","text":"선택","marks":1}]`)}
	body, err := readAgentRow(r, true)
	if err != nil {
		t.Fatal(err)
	}
	start := int64(2)
	segment := comments.Segment{Quote: "선택", Start: &start, Prefix: "앞 "}
	if _, err := body.replace(&r, segment, "새 선택"); err != nil {
		t.Fatal(err)
	}
	var parts []part
	if json.Unmarshal(r.Content, &parts) != nil || len(parts) != 2 || *parts[0].Text != "앞 " ||
		*parts[1].Text != "새 선택" || *parts[1].Marks != 1 || !r.valid(nil, nil) {
		t.Fatalf("lost the first selected character's mark %s", r.Content)
	}
}

func TestAgentInsertsBesideSelectedAttachment(t *testing.T) {
	const before = `{"type":"text","text":"앞","marks":1}`
	const after = `{"type":"text","text":"뒤","marks":2}`
	const rawIDs = `[{"prefix":"8","start":20,"count":3}]`
	attachment := fmt.Sprintf(`{"type":"link","file_id":%q,"name":"첨부"}`, uid(30))
	format := func(parts ...string) string { return "[" + strings.Join(parts, ",") + "]" }
	for _, tc := range []struct {
		name, replacement, want string
		beforeCount             int64
	}{
		{"before", "새 \ufffc", format(before, `{"type":"text","text":"새 "}`, attachment, after), 1},
		{"after", "\ufffc 새", format(before, attachment, `{"type":"text","text":" 새"}`, after), 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r := row{ID: uid(20), Content: []byte(format(before, attachment, after)), CRDT: []byte(rawIDs)}
			body, err := readAgentRow(r, true)
			if err != nil {
				t.Fatal(err)
			}
			start := int64(1)
			quote := comments.Segment{Quote: "\ufffc", Start: &start, Prefix: "앞", Suffix: "뒤"}
			if _, err := body.replace(&r, quote, tc.replacement); err != nil {
				t.Fatal(err)
			}
			if string(r.Content) != tc.want || !r.valid(nil, map[string]bool{uid(30): true}) {
				t.Fatal(string(r.Content), string(r.CRDT))
			}
			var spans []agentSpan
			if json.Unmarshal(r.CRDT, &spans) != nil || len(spans) != 3 || spans[1].Count != 2 ||
				spans[0] != (agentSpan{"8", 20, tc.beforeCount}) ||
				spans[2] != (agentSpan{"8", 20 + tc.beforeCount, 3 - tc.beforeCount}) {
				t.Fatal("lost original atom IDs", string(r.CRDT))
			}
		})
	}
}

func TestAgentCombinesOnlyEquivalentTextRuns(t *testing.T) {
	for _, marks := range []int{1, 2} {
		content := fmt.Sprintf(`[{"type":"text","text":"시작 A","marks":1},{"type":"text","text":"B 끝","marks":%d}]`, marks)
		r := row{ID: uid(20), Content: []byte(content)}
		body, err := readAgentRow(r, false)
		if err != nil {
			t.Fatal(err)
		}
		_, err = body.replace(&r, comments.Segment{}, "시작 변경 끝")
		if marks == 2 {
			if err == nil || string(r.Content) != content {
				t.Fatal("different inline marks were flattened")
			}
			continue
		}
		if err != nil || !r.valid(nil, nil) || !strings.Contains(string(r.Content), "시작 변경 끝") ||
			!strings.Contains(string(r.Content), `"marks":1`) {
			t.Fatal(err, string(r.Content), string(r.CRDT))
		}
	}
}

func TestAgentReplacementCanCrossExhaustedDeletedKeys(t *testing.T) {
	old := fmt.Sprintf(`[{"prefix":%q,"start":0,"count":1},{"prefix":"f","start":0,"count":1}]`, strings.Repeat("0", 503))
	result, err := editAgentSpans([]byte(old), 2, 0, 1, 3)
	text := "시험 중"
	if err != nil || !validCRDT(result, []part{{Type: "text", Text: &text}}) ||
		!strings.Contains(string(result), `"prefix":"f"`) {
		t.Fatal(err, string(result))
	}
}

func TestAgentShortensSelectionByOneFormattedRun(t *testing.T) {
	const before = `{"type":"text","text":"📅","marks":1}`
	const remove = `{"type":"text","text":"오늘","marks":2,"href":"https://example.org"}`
	const after = `{"type":"text","text":"마감","marks":4}`
	r := row{ID: uid(20), Content: []byte("[" + before + "," + remove + "," + after + "]")}
	body, err := readAgentRow(r, true)
	if err != nil {
		t.Fatal(err)
	}
	start := int64(2)
	segment := comments.Segment{Quote: "오늘마감", Prefix: "📅", Start: &start}
	if _, err := body.replace(&r, segment, "마감"); err != nil {
		t.Fatal(err)
	}
	if !r.valid(nil, nil) || string(r.Content) != "["+before+","+after+"]" {
		t.Fatalf("changed adjacent formatting: %s", r.Content)
	}
	var spans []agentSpan
	want := []agentSpan{{"8", 0, 1}, {"8", 3, 2}}
	if json.Unmarshal(r.CRDT, &spans) != nil || !reflect.DeepEqual(spans, want) {
		t.Fatalf("changed retained IDs: %s", r.CRDT)
	}
}
