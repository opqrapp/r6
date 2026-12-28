package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"r6/server/internal/comments"
)

func agentRows(t *testing.T) (*agentTask, *sql.Tx) {
	t.Helper()
	db, err := openDB(t.Context(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	tx, err := db.BeginTx(t.Context(), nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { tx.Rollback() })
	return &agentTask{run: comments.Run{Document: uid(10)}, cursor: uid(20)}, tx
}

func TestAgentOutlineOrder(t *testing.T) {
	task, tx := agentRows(t)
	add := func(id int, parent any, rank, text string) {
		t.Helper()
		_, err := tx.Exec(`INSERT INTO rows(id,document,parent,rank,content) VALUES(?,?,?,?,?)`,
			uid(id), task.run.Document, parent, rank, fmt.Sprintf(`[{"type":"text","text":%q}]`, text))
		if err != nil {
			t.Fatal(err)
		}
	}
	// The rank of the first sibling is also a prefix of its successor.
	add(21, nil, "801", "B")
	add(20, nil, "8", "A")
	add(24, uid(20), "801", "A2")
	add(23, uid(20), "8", "A1")
	add(26, uid(21), "8", "B1")
	add(25, uid(23), "8", "A1a")
	check := func(resource, want string) {
		t.Helper()
		got, err := task.readRows(t.Context(), tx, resource)
		if err != nil || got != want {
			t.Errorf("%s: got %q, want %q, err %v", resource, got, want, err)
		}
	}
	const branch = "A\n  A1\n    A1a\n  A2\n"
	check("near", "A\nB\n")
	check("branch", branch)
	check("start", branch+"B\n  B1\n")

	// The row limit must cut the traversal in the same order.
	for i := range 96 {
		add(100+i, uid(23), fmt.Sprintf("a%02x1", i), "child")
	}
	check("start", "A\n  A1\n    A1a\n"+strings.Repeat("    child\n", 93))
}

func TestAgentReadByteLimit(t *testing.T) {
	task, tx := agentRows(t)
	path := filepath.Join(t.TempDir(), "test.txt")
	for _, size := range []int{readBytes, readBytes + 1} {
		const marker = "\n[truncated]"
		prefix := strings.Repeat("a", readBytes-len(marker)-1)
		text := prefix + "한" + strings.Repeat("b", size-len(prefix)-len("한")-1)
		want := text + "\n"
		if err := os.WriteFile(path, []byte(want), 0600); err != nil {
			t.Fatal(err)
		}
		_, err := tx.Exec(`INSERT OR REPLACE INTO rows(id,document,parent,rank,content) VALUES(?,?,NULL,'8',?)`,
			task.cursor, task.run.Document, fmt.Sprintf(`[{"type":"text","text":%q}]`, text))
		if err != nil {
			t.Fatal(err)
		}
		if size > readBytes {
			want = prefix + marker
		}
		if got, complete, err := readTextAsset(path); err != nil || got != want || complete != (size == readBytes) {
			t.Errorf("file %d bytes: got %d, want %d, err %v", size, len(got), len(want), err)
		}
		if got, err := task.readRows(t.Context(), tx, "start"); err != nil || got != want {
			t.Errorf("outline %d bytes: got %d, want %d, err %v", size, len(got), len(want), err)
		}
	}
}
