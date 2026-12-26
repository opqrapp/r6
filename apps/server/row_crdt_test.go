package main

import (
	"encoding/json/jsontext"
	"strings"
	"testing"
)

func TestCRDTSpanValidation(t *testing.T) {
	// Match Swift's Unicode scalar count, including combining Jamo and ZWJ.
	text := "가👩🏽‍💻"
	content := []part{{Type: "style"}, {Type: "text", Text: &text}, {Type: "link"}}
	const start = `{"prefix":"8","start":0,"count":2}`
	const end = `{"prefix":"9","start":1,"count":5}`
	valid := "[" + start + "," + end + "]"
	if !validCRDT(jsontext.Value(valid), content) || !validCRDT(jsontext.Value("[]"), nil) {
		t.Fatal("valid spans rejected")
	}
	for _, invalid := range []string{
		`null`, `[]`, `[null]`, `[{}]`,
		`[{"prefix":"8","start":4294967290,"count":7}]`,
		`[{"prefix":"8","start":-1,"count":7}]`,
		`[{"prefix":"8","count":7}]`,
		`[{"prefix":"8","start":0,"count":7,"extra":1}]`,
		"[" + end + "," + start + "]", "[" + start + "," + strings.Replace(end, "9", "8", 1) + "]",
		strings.Replace(valid, "9", "A", 1), strings.Replace(valid, "9", strings.Repeat("a", 504), 1),
		strings.Replace(valid, "5", "6", 1), strings.Replace(valid, "5", "4", 1),
		strings.Replace(valid, "2", "0", 1),
	} {
		if validCRDT(jsontext.Value(invalid), content) {
			t.Errorf("invalid spans accepted: %q", invalid)
		}
	}
}
