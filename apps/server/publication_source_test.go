package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestPublicationKeepsWholeOutline(t *testing.T) {
	h := serve(t, t.TempDir())
	child := func(id, parent, position int) string {
		return strings.Replace(line(id, position, "하위 행"), `"position"`, fmt.Sprintf(`"parent":%q,"position"`, uid(parent)), 1)
	}
	// IDs and sibling order deliberately differ. Children of the first
	// sibling must be emitted before the second sibling, at every level.
	outline := strings.Join([]string{
		line(90, 0, "첫 행"), child(80, 90, 0), child(40, 80, 0),
		child(70, 90, 1), line(60, 1, "다음 행"), child(50, 60, 0),
	}, ",")
	expect(t, call(h, "POST", changes, op(1, document(10, 0, outline), document(11, 0, line(30, 0, "제외")))), 200)
	preview := prefix + "/publications/" + uid(10) + "?preview=1"
	rows := webManagement(t, h, preview, "").Current.Rows
	expected := []struct{ id, depth int }{{90, 0}, {80, 1}, {40, 2}, {70, 1}, {60, 0}, {50, 1}}
	if len(rows) != len(expected) {
		t.Fatal(len(rows))
	}
	for i, item := range expected {
		if rows[i].ID != uid(item.id) || rows[i].Depth != item.depth {
			t.Fatalf("row %d: %+v", i, rows[i])
		}
	}
}

func TestPrivatePublicationOnlyTracksPublicContent(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "공동")))), 200)
	preview := prefix + "/private-publications/" + uid(30) + "?preview=1"
	tab := tabsPath + "/" + uid(30)
	archive := fmt.Sprintf(`{"name":"개인","isSaved":true,"comments":["첫 댓글"],
		"rows":[{"id":%q,"depth":0,"content":[{"type":"link","file_id":%q,"name":"내부 제목"},
		{"type":"file","asset_id":%q},{"type":"file","asset_id":%q}]}],
		"files":[{"id":%q,"asset":{"hash":%q,"size":3},"bytes":"YWJj"}]}`,
		uid(40), uid(50), uid(60), uid(60), uid(60), checksum("abc"))
	write := func(revision int, data string) {
		t.Helper()
		expect(t, call(h, "POST", tab, tabChange(100, revision, "write", data)), 200)
	}
	write(0, archive)
	first := webManagement(t, h, preview, "").Current
	if len(first.Files) != 1 || first.Rows[0].Content[0] != (part{Type: "link"}) {
		t.Fatal(first)
	}
	hidden := strings.NewReplacer("첫 댓글", "새 댓글", "내부 제목", "바뀐 제목", uid(50), uid(51)).Replace(archive)
	write(1, hidden)
	next := webManagement(t, h, preview, "").Current
	if first.Revision == next.Revision || first.Source != next.Source {
		t.Fatal("private fields changed the web copy")
	}
	for i, invalid := range []string{
		strings.Replace(archive, `"depth":0`, `"depth":1`, 1),
		strings.Replace(archive, "YWJj", "YWJk", 1),
		strings.Replace(archive, `"size":3`, `"size":1`, 1),
	} {
		write(i+2, invalid)
		expect(t, call(h, "GET", preview, ""), 400)
	}
	write(5, strings.Replace(archive, uid(60), uid(61), 1))
	expect(t, call(h, "GET", preview, ""), 409)
}
