package main

import (
	"encoding/json/jsontext"
	"encoding/json/v2"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"

	"r6/server/internal/comments"
)

func agentPlainContent(text string) (jsontext.Value, error) {
	if !validText(text, false) {
		return nil, errInvalid
	}
	return json.Marshal([]part{{Type: "text", Text: &text}}, json.OmitZeroStructFields(true))
}

// Cursor reads concatenate text parts. A selection also counts one U+FFFC per
// attachment or file link, matching WorkspaceContent.commentText on the Mac.
type agentRowText struct {
	parts   []part
	text    string
	objects int
	quoted  bool
}

func readAgentRow(r row, quoted bool) (agentRowText, error) {
	b := agentRowText{quoted: quoted}
	if len(r.Content) > 2<<20 {
		return b, errTooLarge
	}
	if json.Unmarshal(r.Content, &b.parts, json.RejectUnknownMembers(true)) != nil || b.parts == nil {
		return b, errInvalid
	}
	var body strings.Builder
	for _, p := range b.parts {
		switch p.Type {
		case "style":
		case "text":
			if p.Text == nil {
				return b, errInvalid
			}
			body.WriteString(*p.Text)
		default:
			b.objects++
			if quoted {
				body.WriteRune('\ufffc')
			}
		}
	}
	b.text = body.String()
	return b, nil
}

func (b agentRowText) label() string {
	title := b.text
	if b.quoted && b.objects > 0 {
		title = strings.ReplaceAll(title, "\ufffc", "")
	}
	if len(title) > 160 {
		cut := 160
		for !utf8.RuneStart(title[cut]) {
			cut--
		}
		title = title[:cut] + "…"
	}
	if b.objects > 0 {
		return fmt.Sprintf("%s (첨부·링크 %d개)", strconv.Quote(title), b.objects)
	}
	if title == "" {
		return "빈 행"
	}
	return strconv.Quote(title)
}

func (b agentRowText) bounds(s comments.Segment) (int, int, error) {
	if !b.quoted {
		return 0, len(b.text), nil
	}
	start, end, ok := s.ByteRange(b.text)
	if !ok {
		return 0, 0, errConflict
	}
	return start, end, nil
}

// A model returns a complete new line or quote. Narrow it to the single
// changed range before assigning any new IDs, especially for repeated text.
func agentTextDelta(old, replacement string) (int, int, string) {
	first := 0
	for first < len(old) && first < len(replacement) {
		a, size := utf8.DecodeRuneInString(old[first:])
		b, _ := utf8.DecodeRuneInString(replacement[first:])
		if a != b {
			break
		}
		first += size
	}
	last, remaining := len(old), len(replacement)
	for last > first && remaining > first {
		a, size := utf8.DecodeLastRuneInString(old[first:last])
		b, _ := utf8.DecodeLastRuneInString(replacement[first:remaining])
		if a != b {
			break
		}
		last -= size
		remaining -= size
	}
	return first, last, replacement[first:remaining]
}

// Identically formatted adjacent parts can be split in the sync log. Leave
// additional metadata intact by joining only plain text with equal marks/URL.
func sameAgentFormat(a, b part) bool {
	if a.Type != "text" || b.Type != "text" || b.Text == nil {
		return false
	}
	a.Text = b.Text
	if a.Marks != nil && b.Marks != nil && *a.Marks == *b.Marks {
		a.Marks = b.Marks
	}
	if a.Href != nil && b.Href != nil && *a.Href == *b.Href {
		a.Href = b.Href
	}
	return a == b
}

// Never remove an attachment or silently flatten distinct marks or links.
func (b *agentRowText) splice(start, end int, inserted string, atQuoteStart bool) (int64, error) {
	var offset int
	var atoms int64
	hasText := false
	for i, p := range b.parts {
		if p.Type == "style" {
			continue
		}
		if p.Type != "text" {
			if b.quoted {
				stop := offset + len("\ufffc")
				// Text added to a selected attachment belongs beside it,
				// with no formatting borrowed from adjacent text.
				if start == end {
					switch {
					case atQuoteStart && start == offset:
						b.parts = slices.Insert(b.parts, i, part{Type: "text", Text: &inserted})
						return atoms, nil
					case !atQuoteStart && start == stop:
						b.parts = slices.Insert(b.parts, i+1, part{Type: "text", Text: &inserted})
						return atoms + 1, nil
					}
				}
				offset = stop
			}
			atoms++
			continue
		}
		hasText = true
		text := *p.Text
		stop := offset + len(text)
		if start < offset {
			return 0, errInvalid
		}
		// Prepending to a selection inherits that selection's formatting.
		if start < stop || start == stop && start == end && !atQuoteStart {
			last := i
			for stop < end {
				last++
				if last >= len(b.parts) || !sameAgentFormat(p, b.parts[last]) {
					return 0, errInvalid
				}
				stop += len(*b.parts[last].Text)
			}
			tail := *b.parts[last].Text
			left, right := text[:start-offset], tail[len(tail)-(stop-end):]
			updated := left + inserted + right
			if updated == "" && (p.Marks != nil || p.Href != nil) {
				// Empty formatted runs are invalid. Only the matched run disappears.
				b.parts = slices.Delete(b.parts, i, last+1)
				return atoms, nil
			}
			b.parts[i].Text = &updated
			b.parts = slices.Delete(b.parts, i+1, last+1)
			return atoms + int64(utf8.RuneCountInString(left)), nil
		}
		offset += len(text)
		atoms += int64(utf8.RuneCountInString(text))
	}
	if !hasText && !b.quoted && start == 0 && end == 0 {
		b.parts = append(b.parts, part{Type: "text", Text: &inserted})
		return atoms, nil
	}
	return 0, errInvalid
}

func (b agentRowText) replace(r *row, segment comments.Segment, replacement string) (string, error) {
	start, end, err := b.bounds(segment)
	if err != nil {
		return "", err
	}
	old := b.text[start:end]
	if old == replacement || !validText(replacement, false) || strings.TrimSpace(replacement) == "" {
		return "", errInvalid
	}
	if len(old) > comments.MaxPreview || len(r.CRDT) > 2<<20 {
		return "", errTooLarge
	}
	if r.CRDT != nil && !validCRDT(r.CRDT, b.parts) {
		return "", errInvalid
	}
	first, last, inserted := agentTextDelta(old, replacement)
	at, err := b.splice(start+first, start+last, inserted, b.quoted && first == 0)
	if err != nil {
		return "", err
	}
	total := utf8.RuneCountInString(b.text)
	if !b.quoted {
		total += b.objects
	}
	removed := int64(utf8.RuneCountInString(old[first:last]))
	crdt, err := editAgentSpans(r.CRDT, int64(total), at, at+removed, int64(utf8.RuneCountInString(inserted)))
	if err != nil {
		return "", err
	}
	content, err := json.Marshal(b.parts, json.OmitZeroStructFields(true))
	if err != nil {
		return "", err
	}
	r.Content, r.CRDT = content, crdt
	return strconv.Quote(old) + " → " + strconv.Quote(replacement), nil
}
