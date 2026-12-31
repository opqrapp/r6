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
		"/Users/dev/report.html", "dotbeam-local:/Users/dev/report.html", "dotbeam-local:file:///tmp/test",
		"dotbeam-local:12345678-1234-4abc-89ab-0123456789AB",
		"dotbeam-local:12345678-1234-4abc-89ab-0123456789ab/path",
		"dotbeam-local:1234567812344abc89ab0123456789ab",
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

func TestLocalLinkLabelsSurviveSyncAndPublication(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	const ref = "dotbeam-local:12345678-1234-4abc-89ab-0123456789ab"
	const parts = `{"type":"text","text":"개발 앱 열기","marks":1,"href":"` + ref + `"},` +
		`{"type":"text","text":" · "},{"type":"text","text":"문서","href":"https://example.org/"}`
	row := strings.Replace(line(20, 0, ""), `{"type":"text","text":""}`, parts, 1)
	payload := op(1, document(10, 0, row))
	expect(t, call(h, "POST", changes, payload), 200)
	log := events(t, serve(t, dir), 0).Events
	if len(log) != 1 || log[0].Payload != payload {
		t.Fatal("local reference did not round-trip with the workspace")
	}
	path := prefix + "/publications/" + uid(10)
	preview := webManagement(t, h, path+"?preview=1", "").Current
	content := preview.Rows[0].Content
	if len(content) != 3 || content[0].Href != nil || content[0].Marks == nil || *content[0].Marks != 1 {
		t.Fatal("publication must remove the reference and retain text styling")
	}
	state := postForReaders(t, h, path, "")
	page := expect(t, readerRequest(h, "GET", state.Path, "", nil), 200)
	if strings.Contains(page, ref) || strings.Contains(page, "ZgotmplZ") ||
		!strings.Contains(page, "<strong>개발 앱 열기</strong> · ") || !strings.Contains(page, `href="https://example.org/"`) {
		t.Fatal("expected a local label and a working web link in the public edition")
	}
}
