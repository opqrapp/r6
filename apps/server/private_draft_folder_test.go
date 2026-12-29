package main

import (
	"encoding/json/v2"
	"strings"
	"testing"

	"r6/server/internal/privatetabs"
)

func TestPrivateDraftFolder(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	guest := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(guest.Email, "viewer")), 200)
	index := func(token string, folder *privatetabs.Folder) *privatetabs.Folder {
		t.Helper()
		body, err := json.Marshal(privatetabs.Views{ClientID: uid(51), Open: []string{}, Folder: folder})
		if err != nil {
			t.Fatal(err)
		}
		raw := expect(t, requestAs(h, token, "POST", tabsPath, string(body)), 200)
		var got privatetabs.Index
		if err := json.Unmarshal([]byte(raw), &got); err != nil || len(got.Tabs) != 0 {
			t.Fatalf("folder must not consume a private tab: %s %v", raw, err)
		}
		return got.Folder
	}
	folder := privatetabs.Folder{ID: uid(50), Name: "초안"}
	created := index(testToken, &folder)
	if created == nil || created.Revision != 1 || created.ID != folder.ID || index(otherToken, nil) != nil {
		t.Fatalf("wrong initial folder or private folder leaked: %+v", created)
	}
	renamed := *created
	renamed.Name, renamed.Parent = "아이디어", uid(52)
	updated := index(testToken, &renamed)
	if updated == nil || updated.Revision != 2 || updated.Name != renamed.Name || updated.Parent != renamed.Parent {
		t.Fatal(updated)
	}
	if stale := index(testToken, created); stale == nil || *stale != *updated {
		t.Fatalf("stale rename replaced the winning folder: %+v", stale)
	}
	deleted := *updated
	deleted.Deleted = true
	index(testToken, &deleted)
	h = serve(t, dir)
	if got := index(testToken, &folder); got == nil || !got.Deleted || got.Revision != 3 {
		t.Fatalf("opening another device recreated a deleted folder: %+v", got)
	}
	folder.ID, folder.Revision = uid(53), 3
	if got := index(testToken, &folder); got == nil || got.Deleted || got.ID != folder.ID || got.Revision != 4 {
		t.Fatal(got)
	}
	if raw := expect(t, requestAs(h, otherToken, "GET", prefix+"/entries", ""), 200); strings.Contains(raw, folder.ID) {
		t.Fatal(raw)
	}
	if len(events(t, h, 0).Events) != 1 {
		t.Fatal("folder metadata was written into the shared history")
	}
	for _, name := range []string{"", ".", "..", "공유/폴더", "a\n", strings.Repeat("가", 400)} {
		folder.Name = name
		body, err := json.Marshal(privatetabs.Views{ClientID: uid(51), Open: []string{}, Folder: &folder})
		if err != nil {
			t.Fatal(err)
		}
		expect(t, call(h, "POST", tabsPath, string(body)), 400)
	}
}
