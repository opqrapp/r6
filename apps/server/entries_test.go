package main

import (
	"encoding/json/v2"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func TestWorkspaceTree(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	defaultResult(t, call(h, "POST", defaultPath, ""))
	const path = prefix + "/entries"
	expect(t, call(h, "GET", path, ""), 404)
	expect(t, call(h, "GET", path+"?after=0", ""), 400)
	doc := fmt.Sprintf(`{"id":%q,"kind":"document","parent":%q,"name":"문서","rows":[{"id":%q,"position":0,"content":[{"type":"text","text":"비공개 본문"}]}],"removed":[]}`, uid(2), uid(101), uid(3))
	expect(t, call(h, "POST", changes, op(1, folder(1), doc)), 200)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	raw := expect(t, call(h, "GET", path, ""), 200)
	var snapshot treeSnapshot
	if err := json.Unmarshal([]byte(raw), &snapshot, json.RejectUnknownMembers(true)); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(raw, "비공개") || snapshot.Workspace != ws || len(snapshot.Entries) != 2 ||
		snapshot.Entries[0].Parent != nil || snapshot.Entries[1].Kind != "document" ||
		snapshot.Entries[1].Name != "문서" || snapshot.Entries[1].Parent == nil ||
		*snapshot.Entries[1].Parent != uid(101) {
		t.Fatal(raw)
	}
	expect(t, call(h, "PATCH", prefix, `{"deleted":true,"revision":0}`), 200)
	expect(t, call(h, "GET", path, ""), 404)
}

func TestWorkspaceTreeBounds(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, folder(1), folder(2))), 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, "UPDATE entries SET name=? WHERE id=?", strings.Repeat("z", maxTreeNames), uid(101))
	expect(t, call(h, "GET", prefix+"/entries", ""), 413)
}
