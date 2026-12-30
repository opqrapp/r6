package main

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestRankedDeltaValidation(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	child := func(id, parent int, rank string) string {
		return strings.Replace(rankedLine(id, rank), `"rank"`, `"parent":"`+uid(parent)+`","rank"`, 1)
	}
	seed := strings.Join([]string{rankedLine(20, "8"), child(21, 20, "8"), child(22, 21, "8"), rankedLine(23, "9")}, ",")
	expect(t, call(h, "POST", changes, op(1, document(10, 0, seed), document(11, 0, rankedLine(24, "9")))), 200)
	for name, delta := range map[string]string{
		"cycle across untouched rows": document(10, 1, child(20, 22, "9")),
		"missing parent":              document(10, 1, child(21, 100, "8")),
		"foreign parent":              document(10, 1, child(21, 24, "8")),
		"orphan after deletion":       document(10, 1, "", 21),
		"duplicate root rank":         document(10, 1, rankedLine(30, "8")),
		"duplicate child rank":        document(10, 1, child(30, 20, "8")),
		"delete all":                  document(10, 1, "", 20, 21, 22, 23),
	} {
		t.Run(name, func(t *testing.T) {
			expect(t, call(h, "POST", changes, op(2, delta)), 409)
		})
	}
	// Valid final state with an intermediate duplicate rank and dangling child.
	edit := strings.Join([]string{rankedLine(20, "9"), rankedLine(23, "8"), child(22, 23, "8")}, ",")
	expect(t, call(h, "POST", changes, op(2, document(10, 1, edit, 21))), 200)
	db, err := openDB(t.Context(), filepath.Join(root, "v2", ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var count int
	if err := db.QueryRow("SELECT n FROM document_row_counts WHERE document=?", uid(10)).Scan(&count); err != nil || count != 3 {
		t.Fatal(count, err)
	}
	// Simulate a previously committed v2 workspace with no counters.
	sqlExec(t, db, "DROP TRIGGER count_row_insert; DROP TRIGGER count_row_delete; DROP TABLE document_row_counts")
	expect(t, call(h, "POST", changes, op(3, document(10, 2, rankedLine(30, "a")))), 200)
	if err := db.QueryRow("SELECT n FROM document_row_counts WHERE document=?", uid(10)).Scan(&count); err != nil || count != 4 {
		t.Fatal(count, err)
	}
	sqlExec(t, db, "UPDATE document_row_counts SET n=? WHERE document=?", maxRankedRows, uid(10))
	expect(t, call(h, "POST", changes, op(4, document(10, 3, rankedLine(31, "b")))), 413)
}
