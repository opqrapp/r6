package main

import (
	"encoding/json/v2"
	"strings"
	"testing"
)

func TestArchiveRestoreUsesEntryNames(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, folder(1), document(10, 0, line(20, 0, "본문")))), 200)
	parent := strings.Repeat("한", 86)
	title := strings.Repeat("글", 86)
	for _, entry := range []struct{ id, name, parent string }{{uid(101), parent, "/"}, {uid(10), title, parent}} {
		archiveCall(t, h, testToken, reviewedArchive(t, h, entry.id), 200)
		request := archiveRequest{Action: archiveRestore, Workspace: ws, ID: entry.id, Token: storedItem(t, h).Token, Parent: entry.parent}
		for _, bad := range []string{"..", "a/b", "a\\b", "a\n", "\u200b", "   "} {
			request.Name = bad
			archiveCall(t, h, testToken, request, 400)
		}
		request.Name = entry.name
		archiveCall(t, h, testToken, request, 200)
	}
	stream := events(t, h, 4).Events
	if len(stream) != 1 {
		t.Fatal(stream)
	}
	restored, err := parse([]byte(stream[0].Payload), ws)
	if err != nil || len(restored.Changes) != 1 {
		t.Fatal(err)
	}
	c := restored.Changes[0]
	if c.Name != title || c.Parent == nil || *c.Parent != uid(101) {
		t.Fatal(c)
	}
}

func TestArchiveOversizeEscapedNameDoesNotBlockList(t *testing.T) {
	h := serve(t, t.TempDir())
	// The unescaped title fits; its actual JSON representation does not.
	long := strings.Repeat(`"`, 1<<20)
	quoted, err := json.Marshal(long)
	if err != nil {
		t.Fatal(err)
	}
	doc := strings.Replace(document(10, 0, line(20, 0, "본문")), `"문서 10"`, string(quoted), 1)
	expect(t, call(h, "POST", changes, op(1, folder(1), folder(2), underFolder(doc))), 200)
	archiveCall(t, h, testToken, reviewedArchive(t, h, uid(102)), 200)
	before := storedItem(t, h)
	archiveCall(t, h, testToken, archiveRequest{Action: archivePreview, Workspace: ws, ID: uid(10)}, 413)
	archiveCall(t, h, testToken, archiveRequest{Action: archiveMove, Workspace: ws, ID: uid(10), Token: checksum("stale")}, 413)
	if got := storedItem(t, h); got != before || len(events(t, h, 2).Events) != 0 {
		t.Fatal("failed archive changed list or history")
	}
	// A child title may be abbreviated in the summary, never in the snapshot.
	move := reviewedArchive(t, h, uid(101))
	archiveCall(t, h, testToken, move, 200)
	items := archiveCall(t, h, testToken, archiveRequest{Action: archiveList}, 200)
	if len(items) != 2 || items[1].ID != uid(101) || !strings.Contains(items[1].Detail, "…") || len(items[1].Detail) > 1024 {
		t.Fatal("summary not bounded")
	}
	archiveCall(t, h, testToken, archiveRequest{Action: archiveRestore, Workspace: ws, ID: uid(101), Token: items[1].Token}, 200)
	stream := events(t, h, 3).Events
	if len(stream) != 1 {
		t.Fatal("missing restore")
	}
	restored, err := parse([]byte(stream[0].Payload), ws)
	if err != nil || len(restored.Changes) != 2 || restored.Changes[1].Name != long {
		t.Fatal("truncated original", err)
	}
}
