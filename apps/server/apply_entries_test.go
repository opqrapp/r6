package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func TestPlainTextEntryValidation(t *testing.T) {
	h := serve(t, t.TempDir())
	first := strings.Replace(rankedLine(20, "8"), "본문", "A", 1)
	next := strings.Replace(rankedLine(20, "8"), "본문", "B", 1)
	link := func(id int) string {
		return fmt.Sprintf(`{"type":"link","file_id":%q}`, uid(id))
	}
	linked := strings.Replace(rankedLine(21, "9"), `{"type":"text","text":"본문"}`, link(10), 1)
	initial := op(1, document(10, 0, first+","+linked), folder(1))
	expect(t, call(h, "POST", changes, initial), 200)
	db, err := openDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()

	edit := document(10, 1, next)
	parent := func(raw string, id int) string {
		return strings.Replace(raw, "{", fmt.Sprintf(`{"parent":%q,`, uid(id)), 1)
	}
	for _, tc := range []struct {
		name, doc string
		short     bool
		status    int
	}{
		{"one letter", edit, true, 200},
		{"bad CRDT", strings.Replace(edit, `"rank"`, `"crdt":[],"rank"`, 1), true, 400},
		{"invalid text", strings.Replace(edit, `"B"`, `"B\n"`, 1), true, 400},
		{"rename", strings.Replace(edit, "문서", "제목", 1), false, 200},
		{"move", parent(edit, 101), false, 200},
		{"missing parent", parent(edit, 999), false, 409},
		{"self parent", parent(edit, 10), false, 409},
		{"row cycle", document(10, 1, parent(next, 20)), false, 409},
		{"row added", document(10, 1, rankedLine(22, "7")), false, 200},
		{"row removed", document(10, 1, next, 21), false, 200},
		{"rank changed", document(10, 1, rankedLine(20, "7")), false, 200},
		{"duplicate rank", document(10, 1, rankedLine(20, "9")), false, 409},
		{"link removed", document(10, 1, rankedLine(21, "9")), false, 200},
		{"link added", strings.Replace(edit, `"B"}`, `"B"},`+link(10), 1), false, 200},
		{"missing link", strings.Replace(edit, `"B"}`, `"B"},`+link(999), 1), false, 400},
		{"folder link", strings.Replace(edit, `"B"}`, `"B"},`+link(101), 1), false, 400},
		{"href", strings.Replace(edit, `"B"}`, `"B","href":"https://example.org/"}`, 1), false, 200},
		{"stale base", document(10, 3, next), false, 409},
	} {
		t.Run(tc.name, func(t *testing.T) {
			body := op(2, tc.doc)
			change, err := parse([]byte(body), ws)
			if err != nil {
				t.Fatal(err)
			}
			tx, err := db.BeginTx(t.Context(), nil)
			if err != nil {
				t.Fatal(err)
			}
			files, err := change.saveEntries(t.Context(), tx, nil)
			if rollbackErr := tx.Rollback(); rollbackErr != nil {
				t.Fatal(rollbackErr)
			}
			if short := err == nil && files == nil; short != tc.short {
				t.Fatalf("short=%t, want %t (err %v)", short, tc.short, err)
			}
			// Adding an unrelated folder forces full validation against the same initial tree.
			for _, payload := range []string{body, op(2, tc.doc, folder(2))} {
				s := serve(t, t.TempDir())
				expect(t, call(s, "POST", changes, initial), 200)
				expect(t, call(s, "POST", changes, payload), tc.status)
				if tc.status != 200 {
					if len(events(t, s, 1).Events) != 0 {
						t.Fatal("failed edit published an event")
					}
					expect(t, call(s, "POST", changes, op(2, edit)), 200)
				}
			}
		})
	}
}

func BenchmarkPlainTextEdit(b *testing.B) {
	for _, n := range []int{100, 10000, maxEntries} {
		b.Run(fmt.Sprint(n), func(b *testing.B) {
			dir := b.TempDir()
			db, err := openDB(b.Context(), dir)
			if err != nil {
				b.Fatal(err)
			}
			defer db.Close()
			tx, err := db.BeginTx(b.Context(), nil)
			if err != nil {
				b.Fatal(err)
			}
			defer tx.Rollback()
			edit := func(version, base int, text string) operation {
				row := strings.Replace(rankedLine(20, "8"), "본문", text, 1)
				change, err := parse([]byte(op(version, document(10, base, row))), ws)
				if err != nil {
					b.Fatal(err)
				}
				return change
			}
			seed := edit(1, 0, "A")
			for i := 1; i < n; i++ {
				seed.Changes = append(seed.Changes, change{ID: uid(i + 100), Kind: "folder", Name: fmt.Sprint(i)})
			}
			if err := seed.apply(b.Context(), tx, dir, nil); err != nil {
				b.Fatal(err)
			}
			next, prev := edit(2, 1, "B"), edit(3, 2, "A")
			if err := next.apply(b.Context(), tx, dir, nil); err != nil {
				b.Fatal(err)
			}
			next, prev = prev, edit(2, 3, "B")
			for b.Loop() {
				if err := next.apply(b.Context(), tx, dir, nil); err != nil {
					b.Fatal(err)
				}
				next, prev = prev, next
			}
		})
	}
}
