package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestInlineFormatting(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	operation := func(parts string) string {
		row := strings.Replace(line(20, 0, ""), `{"type":"text","text":""}`, parts, 1)
		return op(1, document(10, 0, row))
	}
	for _, invalid := range []string{
		`{"type":"style","style":1,"marks":1}`,
		`{"type":"link","file_id":"` + uid(10) + `","href":"https://example.org"}`,
		`{"type":"text","text":"","marks":2}`,
		`{"type":"text","text":"가","marks":0}`,
		`{"type":"text","text":"가","marks":32}`,
		`{"type":"text","text":"가","marks":1.5}`,
	} {
		expect(t, call(h, "POST", changes, operation(invalid)), 400)
	}
	for _, href := range []string{
		"", "javascript:alert(1)", "file:///tmp/test", "https:///path", "https://:42",
		"https://id:pw@example.org", "https://example.org/a b", "https://example.org/a\tb",
		"https://example.org/?q=%", "https://example.org:", "https://example.org:70000",
		`https://example.org/\`, "https://example.org/" + strings.Repeat("한", 677),
	} {
		part := fmt.Sprintf(`{"type":"text","text":"링크","href":%q}`, href)
		expect(t, call(h, "POST", changes, operation(part)), 400)
	}
	payload := operation(`{"type":"style","style":2},{"type":"text","text":"서식","marks":15},` +
		`{"type":"text","text":"www.a.co","marks":16},` +
		`{"type":"text","text":"링크","marks":31,"href":"https://example.org/주소?q=hello%20world"},` +
		`{"type":"text","text":"별도","href":"http://example.org:80"}`)
	payload = strings.Replace(payload, `"position":0`, `"rank":"8","crdt":[{"prefix":"8","start":0,"count":14}]`, 1)
	expect(t, call(h, "POST", changes, payload), 200)
	body := expect(t, call(h, "GET", searchPath, ""), 200)
	if strings.Contains(body, "example.org") || !strings.Contains(body, "링크") {
		t.Fatal("search must expose the selected label only")
	}
	log := events(t, serve(t, dir), 0).Events
	if len(log) != 1 || log[0].Payload != payload {
		t.Fatal("formatted text parts did not round-trip")
	}
}
