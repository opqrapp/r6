package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func document(id, base int, rows string, removed ...int) string {
	version := ""
	if base > 0 {
		version = fmt.Sprintf(`"base":%q,`, uid(base))
	}
	var deletions []string
	for _, n := range removed {
		deletions = append(deletions, fmt.Sprintf("%q", uid(n)))
	}
	return fmt.Sprintf(`{"id":%q,%s"kind":"document","name":"문서 %d","rows":[%s],"removed":[%s]}`,
		uid(id), version, id, rows, strings.Join(deletions, ","))
}

func line(id, position int, text string) string {
	return fmt.Sprintf(`{"id":%q,"position":%d,"content":[{"type":"text","text":%q}]}`, uid(id), position, text)
}

func TestRowStyle(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	plain := line(20, 0, "기준")
	initial := op(1, document(10, 0, plain))
	expect(t, call(h, "POST", changes, initial), 200)
	const text = `{"type":"text","text":"기준"}`
	const heading = `{"type":"style","style":1}`
	edit := func(content string) string {
		return op(2, document(10, 1, strings.Replace(plain, text, content, 1)))
	}
	for _, invalid := range []string{
		`{"type":"style"}`, `{"type":"style","style":0}`, `{"type":"style","style":12}`,
		`{"type":"style","style":1,"text":"숨김"}`, `{"type":"text","text":"기준","style":1}`,
		text + "," + heading, heading + "," + heading,
	} {
		expect(t, call(h, "POST", changes, edit(invalid)), 400)
	}
	styled := edit(heading + "," + text)
	expect(t, call(h, "POST", changes, styled), 200)
	reopened := serve(t, dir)
	reset := op(3, document(10, 2, plain))
	expect(t, call(reopened, "POST", changes, reset), 200)
	log := events(t, reopened, 0).Events
	if len(log) != 3 || log[0].Payload != initial || log[1].Payload != styled || log[2].Payload != reset {
		t.Fatal("row style changes did not round-trip")
	}
}

func TestCodeBlockBreaks(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	code := `{"type":"style","style":11}`
	lines := `{"type":"text","text":"첫 줄\n\n\t들여쓰기\n"}`
	operation := func(parts string) string {
		row := strings.Replace(line(20, 0, ""), `{"type":"text","text":""}`, parts, 1)
		return op(1, document(10, 0, row))
	}
	for _, invalid := range []string{
		lines, `{"type":"style","style":1},` + lines, lines + "," + code,
		`{"type":"style","style":1,"language":"swift"}`,
		code + `,{"type":"text","text":"line","language":"swift"}`,
		`{"type":"style","style":11,"language":""}`,
		`{"type":"style","style":11,"language":"_js"}`,
		`{"type":"style","style":11,"language":"Swift"}`,
		`{"type":"style","style":11,"language":"` + strings.Repeat("a", 33) + `"}`,
		code + `,{"type":"text","text":"a\rb"}`,
		code + `,{"type":"text","text":"a\u2028b"}`,
		code + `,{"type":"text","text":"a\u2029b"}`,
	} {
		expect(t, call(h, "POST", changes, operation(invalid)), 400)
	}
	payload := operation(code + "," + lines + "," + lines)
	expect(t, call(h, "POST", changes, payload), 200)
	language := `{"type":"style","style":11,"language":"custom-lang_1"}`
	row := strings.Replace(line(20, 0, ""), `{"type":"text","text":""}`, language+","+lines, 1)
	styled := op(2, document(10, 1, row))
	expect(t, call(h, "POST", changes, styled), 200)
	log := events(t, serve(t, dir), 0).Events
	if len(log) != 2 || log[0].Payload != payload || log[1].Payload != styled {
		t.Fatal("multiline code did not round-trip as one row")
	}
}

func TestAtomicMoveAndOfflineFollowup(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	initial := op(1, document(10, 0, line(20, 0, "원본")), document(11, 0, line(21, 0, "대상")))
	expect(t, call(h, "POST", changes, initial), 200)
	source := document(10, 1, line(22, 0, ""), 20)
	// Fail after changing the source. Both entry versions and both trees must roll back.
	invalid := op(2, source, document(11, 1, line(20, 2, "원본")))
	expect(t, call(h, "POST", changes, invalid), 409)
	expect(t, call(h, "POST", changes, op(2, source, document(11, 3, line(20, 1, "원본")))), 409)
	expect(t, call(h, "POST", changes, op(2, document(11, 1, line(20, 1, "원본")))), 409)
	move := op(2, source, document(11, 1, line(20, 1, "원본")))
	expect(t, call(h, "POST", changes, move), 200)
	next := op(3, document(10, 2, line(22, 0, "이어서")))
	expect(t, call(h, "POST", changes, next), 200)
	if raw := expect(t, call(h, "POST", changes, move), 200); raw != `{"seq":2}` {
		t.Fatal(raw)
	}
	if batch := events(t, h, 1); len(batch.Events) != 2 || batch.Events[0].Payload != move || batch.Events[1].Payload != next {
		t.Fatalf("unexpected log: %+v", batch)
	}
	db, err := openDB(t.Context(), filepath.Join(dir, "v2", ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var doc, content string
	if err := db.QueryRow("SELECT document FROM rows WHERE id=?", uid(20)).Scan(&doc); err != nil || doc != uid(11) {
		t.Fatal(doc, err)
	}
	if err := db.QueryRow("SELECT content FROM rows WHERE id=?", uid(22)).Scan(&content); err != nil || !strings.Contains(content, "이어서") {
		t.Fatal(content, err)
	}
}

func TestConcurrentWritersAndStaleBase(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "처음")))), 200)
	results := make(chan int, 2)
	for n := 2; n <= 3; n++ {
		go func() {
			body := op(n, document(10, 1, line(20, 0, fmt.Sprint(n))))
			results <- call(h, "POST", changes, body).Code
		}()
	}
	a, b := <-results, <-results
	if !((a == 200 && b == 409) || (a == 409 && b == 200)) {
		t.Fatal(a, b)
	}
	if len(events(t, h, 1).Events) != 1 {
		t.Fatal("stale edit advanced the event log")
	}
}

func TestValidationBeforePublication(t *testing.T) {
	h := serve(t, t.TempDir())
	first := line(20, 0, "기준")
	doc := document(10, 0, first)
	cycle := strings.Replace(first, `"position":0`, `"position":0,"parent":"`+uid(20)+`"`, 1)
	withParent := func(n, parent int) string {
		return strings.Replace(folder(n), `"kind"`, fmt.Sprintf(`"parent":%q,"kind"`, uid(parent+100)), 1)
	}
	for _, test := range []struct {
		name, body string
		status     int
	}{
		{"unknown field", strings.Replace(seed, "{", `{"other":0,`, 1), 400},
		{"duplicate field", strings.Replace(seed, "{", `{"seed":true,`, 1), 400},
		{"missing assets", strings.Replace(seed, `,"assets":[]`, "", 1), 400},
		{"missing position", strings.Replace(op(1, doc), `"position":0,`, "", 1), 400},
		{"invalid text", strings.Replace(op(1, doc), "기준", `a\nb`, 1), 400},
		{"missing file", strings.Replace(op(1, doc), `"type":"text","text":"기준"`, `"type":"link","file_id":"`+uid(31)+`"`, 1), 400},
		{"folder cycle", op(1, withParent(1, 2), withParent(2, 1)), 409},
		{"duplicate sibling", op(1, folder(1), strings.Replace(folder(2), "폴더 2", "폴더 1", 1)), 409},
		{"row cycle", op(1, document(10, 0, cycle)), 409},
		{"duplicate row", op(1, document(10, 0, first+","+first)), 400},
		{"empty document", op(1, document(10, 0, "")), 409},
		{"duplicate position", op(1, document(10, 0, first+","+line(21, 0, "둘"))), 409},
	} {
		t.Run(test.name, func(t *testing.T) {
			expect(t, call(h, "POST", changes, test.body), test.status)
		})
	}
	expect(t, call(h, "POST", changes, op(1, withParent(1, 2), folder(2), doc)), 200)
}
