package main

import (
	"database/sql"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func rankedLine(id int, rank string) string {
	return fmt.Sprintf(`{"id":%q,"rank":%q,"content":[{"type":"text","text":"본문"}]}`, uid(id), rank)
}

func TestRankValidation(t *testing.T) {
	h := serve(t, t.TempDir())
	first := rankedLine(20, "8")
	for _, bad := range []string{
		`"rank":""`, `"rank":"0"`, `"rank":"10"`, `"rank":"A"`, `"rank":"𝟏"`, `"rank":"a\u0000b"`,
		`"rank":7`, `"rank":null`, `"rank":"1","position":0`, `"rank":"1","position":null`,
		`"rank":null,"position":0`, `"position":-1`, `"position":9223372036854775808`,
		`"rank":"` + strings.Repeat("1", 513) + `"`,
	} {
		invalid := strings.Replace(first, `"rank":"8"`, bad, 1)
		expect(t, call(h, "POST", changes, op(1, document(10, 0, invalid))), 400)
	}
	expect(t, call(h, "POST", changes, op(1, document(10, 0, first+","+line(21, 0, "둘")))), 400)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, first+","+rankedLine(21, "8")))), 409)
	child := strings.Replace(rankedLine(21, "8"), `"rank"`, `"parent":"`+uid(20)+`","rank"`, 1)
	valid := strings.Join([]string{first, child, rankedLine(22, strings.Repeat("f", 512))}, ",")
	expect(t, call(h, "POST", changes, op(1, document(10, 0, valid))), 200)
	if key, ok := (row{Position: []byte(fmt.Sprint(math.MaxInt64))}).orderKey(); !ok || key != "87fffffffffffffff8" {
		t.Fatal(key)
	}
}

func TestSameGapAfterRebase(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	initial := op(1, document(10, 0, rankedLine(20, "7")+","+rankedLine(21, "9")))
	expect(t, call(h, "POST", changes, initial), 200)
	expect(t, call(h, "POST", changes, op(2, document(10, 1, rankedLine(22, "8b")))), 200)
	expect(t, call(h, "POST", changes, op(3, document(10, 1, rankedLine(23, "8a")))), 409)
	expect(t, call(h, "POST", changes, op(4, document(10, 2, rankedLine(23, "8a")))), 200)
	db, err := openDB(t.Context(), filepath.Join(dir, "v2", ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var keys string
	if err := db.QueryRow("SELECT group_concat(rank,',' ORDER BY rank) FROM rows").Scan(&keys); err != nil || keys != "7,8a,8b,9" {
		t.Fatal(keys, err)
	}
}

func TestLegacyRankMigration(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	dir := filepath.Join(root, "v2", ws)
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	legacy, err := sql.Open("sqlite", filepath.Join(dir, "workspace.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer legacy.Close()
	sqlExec(t, legacy, `
        CREATE TABLE entries (id TEXT PRIMARY KEY, kind TEXT NOT NULL, parent TEXT, name TEXT NOT NULL, asset TEXT, version TEXT NOT NULL) STRICT;
        CREATE TABLE events (seq INTEGER PRIMARY KEY, operation TEXT UNIQUE NOT NULL, digest TEXT NOT NULL, payload TEXT NOT NULL) STRICT;
        CREATE TABLE rows (id TEXT PRIMARY KEY, document TEXT NOT NULL, parent TEXT, position INTEGER NOT NULL, content TEXT NOT NULL) STRICT;
        CREATE INDEX row_order ON rows(document,parent,position);`)
	original := op(1, document(10, 0, line(20, 0, "기존")))
	sqlExec(t, legacy, "INSERT INTO events VALUES(1,?,?,?)", uid(1), checksum(original), original)
	sqlExec(t, legacy, "INSERT INTO entries VALUES(?,'document',NULL,'문서 10',NULL,?)", uid(10), uid(1))
	content := `[{"type":"text","text":"기존"}]`
	sqlExec(t, legacy, "INSERT INTO rows VALUES(?,?,NULL,-1,?)", uid(20), uid(10), content)
	// A failed upgrade must leave all old columns and rows intact for retry.
	if db, err := openDB(t.Context(), dir); err == nil {
		db.Close()
		t.Fatal("corrupt position accepted")
	}
	sqlExec(t, legacy, "UPDATE rows SET position=0")
	if err := legacy.Close(); err != nil {
		t.Fatal(err)
	}
	db, err := openDB(t.Context(), dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var rank, text string
	if err := db.QueryRow("SELECT rank,content FROM rows WHERE id=?", uid(20)).Scan(&rank, &text); err != nil || rank != "800000000000000008" || text != content {
		t.Fatal(rank, text, err)
	}
	second := op(2, document(10, 1, line(21, 1, "이전 앱")))
	expect(t, call(h, "POST", changes, second), 200)
	inserted := op(3, document(10, 2, rankedLine(22, "80000000000000000b")))
	expect(t, call(h, "POST", changes, inserted), 200)
	restarted := serve(t, root)
	expect(t, call(restarted, "POST", changes, op(4, document(10, 3, line(22, 2, "구형")))), 409)
	if got := expect(t, call(restarted, "POST", changes, original), 200); got != `{"seq":1}` {
		t.Fatal(got)
	}
	batch := events(t, restarted, 0).Events
	if len(batch) != 3 || batch[0].Payload != original || batch[0].Digest != checksum(original) || batch[1].Payload != second || batch[2].Payload != inserted {
		t.Fatal("history changed during migration")
	}
}

func TestFirstSparseDeletion(t *testing.T) {
	h := serve(t, t.TempDir())
	initial := op(1, document(10, 0, line(20, 0, "첫째")+","+line(21, 1, "둘째")))
	expect(t, call(h, "POST", changes, initial), 200)
	expect(t, call(h, "POST", changes, op(2, document(10, 1, "", 20))), 200)
	expect(t, call(h, "POST", changes, op(3, document(10, 2, line(21, 0, "덮어쓰기")))), 409)
}
