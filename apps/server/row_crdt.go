package main

import (
	"bytes"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"fmt"
	"io"
	"unicode/utf8"
)

// A span describes contiguous, immutable sequence IDs. Their byte order is
// prefix + eight hex digits + '8'. The client never expands untrusted counts.
func validCRDT(raw jsontext.Value, content []part) bool {
	const maxSpans = 1 << 18
	remaining := 0
	for _, p := range content {
		switch p.Type {
		case "style":
		case "text":
			remaining += utf8.RuneCountInString(*p.Text)
		default:
			remaining++
		}
	}
	decoder := jsontext.NewDecoder(bytes.NewReader(raw))
	if token, err := decoder.ReadToken(); err != nil || token.Kind() != '[' {
		return false
	}
	previous := ""
	for n := 0; decoder.PeekKind() != ']'; n++ {
		var span struct {
			Prefix string  `json:"prefix"`
			Start  *uint32 `json:"start"`
			Count  uint32  `json:"count"`
		}
		if n >= maxSpans || json.UnmarshalDecode(decoder, &span, json.RejectUnknownMembers(true)) != nil ||
			len(span.Prefix) < 1 || len(span.Prefix) > 512-9 || span.Start == nil ||
			span.Count == 0 || uint64(span.Count) > uint64(remaining) ||
			uint64(*span.Start)+uint64(span.Count) > 1<<32 {
			return false
		}
		for _, b := range []byte(span.Prefix) {
			if !(b >= '0' && b <= '9' || b >= 'a' && b <= 'f') {
				return false
			}
		}
		if previous >= fmt.Sprintf("%s%08x8", span.Prefix, *span.Start) {
			return false
		}
		previous = fmt.Sprintf("%s%08x8", span.Prefix, *span.Start+(span.Count-1))
		remaining -= int(span.Count)
	}
	if _, err := decoder.ReadToken(); err != nil || remaining != 0 {
		return false
	}
	_, err := decoder.ReadToken()
	return err == io.EOF
}
