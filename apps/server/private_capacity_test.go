package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestPrivateSeparatedCapacity(t *testing.T) {
	h := serve(t, t.TempDir())
	h.objects = newMemoryObjects()
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
	id := uid(33)
	tab := tabsPath + "/" + id
	compact := tab + "?assets=1"
	var parts, files []string
	for i := range 12 {
		body := strings.Repeat(string(rune('a'+i)), 4<<20)
		hash := checksum(body)
		expect(t, call(h, "PUT", tab+"/assets/"+hash, body), 204)
		parts = append(parts, fmt.Sprintf(`{"type":"file","asset_id":%q,"name":"원본"}`, uid(40+i)))
		files = append(files, fmt.Sprintf(`{"id":%q,"bytes":"","asset":{"hash":%q,"size":%d,"format":"application/octet-stream"}}`, uid(40+i), hash, len(body)))
	}
	raw := fmt.Sprintf(`{"name":"대용량","isSaved":true,"rows":[{"id":%q,"depth":0,"content":[%s]}],"files":[%s]}`, uid(9), strings.Join(parts, ","), strings.Join(files, ","))
	write := tabChange(70, 0, "write", raw)
	expect(t, call(h, "POST", compact, write), 200)
	expect(t, call(h, "POST", compact, write), 200)
	if privateRead(t, h, compact) != raw {
		t.Fatal("compact receipt changed")
	}
	expect(t, call(h, "GET", tab, ""), 413)
	if err := h.syncAttachments(t.Context()); err != nil {
		t.Fatal(err)
	}
	if privateRead(t, h, compact) != raw {
		t.Fatal("migration changed the compact archive")
	}
	in := transferRequest{RequestID: uid(81), Destination: other, Entries: []string{id}, Private: map[string]int64{id: 1}, Preview: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	sendTransfer(t, h, in, 200, "")
	body := strings.Repeat("l", 4<<20)
	if got := expect(t, call(h, "GET", moveToOther+"/assets/"+checksum(body), ""), 200); got != body {
		t.Fatal("transferred body")
	}
}
