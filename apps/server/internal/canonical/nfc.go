// Package canonical keeps server string comparisons consistent with Swift.
package canonical

import (
	"slices"
	"strings"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"
)

// NFC does not add the stream-safe joiners x/text inserts after 30 non-starters.
// A U+034F supplied by the user is a real character and a normalization boundary.
func NFC(text string) string {
	if !strings.Contains(text, norm.GraphemeJoiner) {
		return normalize(text)
	}
	var out strings.Builder
	out.Grow(len(text))
	for {
		part, rest, more := strings.Cut(text, norm.GraphemeJoiner)
		out.WriteString(normalize(part))
		if !more {
			return out.String()
		}
		out.WriteString(norm.GraphemeJoiner)
		text = rest
	}
}

// Only recompose the runs containing inserted joiners. Adjacent text may be
// a long row, including Hangul that would expand substantially under NFD.
func normalize(text string) string {
	stream := norm.NFC.String(text)
	at := strings.Index(stream, norm.GraphemeJoiner)
	if at < 0 {
		return stream
	}
	var out strings.Builder
	out.Grow(len(stream))
	for at >= 0 {
		start := at
		for start > 0 {
			_, width := utf8.DecodeLastRuneInString(stream[:start])
			start -= width
			if norm.NFC.PropertiesString(stream[start:]).BoundaryBefore() {
				break
			}
		}
		end := len(stream)
		for i, r := range stream[at:] {
			if r != '\u034f' && norm.NFC.PropertiesString(stream[at+i:]).BoundaryBefore() {
				end = at + i
				break
			}
		}
		out.WriteString(stream[:start])
		compose(&out, norm.NFD.String(stream[start:end]))
		stream = stream[end:]
		at = strings.Index(stream, norm.GraphemeJoiner)
	}
	out.WriteString(stream)
	return out.String()
}

// Reorder each combining sequence in linear space, even for a single long
// grapheme. Only the distinct combining classes (at most 255) need sorting.
func compose(out *strings.Builder, decomposed string) {
	var marks [256][]byte
	var classes []uint8
	var starter rune = -1
	flush := func(next rune) {
		slices.Sort(classes)
		blocked := false
		for _, class := range classes {
			group := marks[class]
			for starter >= 0 && len(group) > 0 {
				r, n := utf8.DecodeRune(group)
				if !combine(&starter, r) {
					break // An uncombined mark blocks its own class.
				}
				group = group[n:]
			}
			marks[class] = group
			blocked = blocked || len(group) != 0
		}
		if !blocked && starter >= 0 && next >= 0 && combine(&starter, next) {
			classes = classes[:0]
			return
		}
		if starter >= 0 {
			out.WriteRune(starter)
		}
		starter = next
		for _, class := range classes {
			out.Write(marks[class])
			marks[class] = marks[class][:0]
		}
		classes = classes[:0]
	}
	for i, r := range decomposed {
		if r == '\u034f' {
			continue // All authored joiners were split off before decomposition.
		}
		class := norm.NFD.PropertiesString(decomposed[i:]).CCC()
		if class == 0 {
			flush(r)
			continue
		}
		if len(marks[class]) == 0 {
			classes = append(classes, class)
		}
		marks[class] = utf8.AppendRune(marks[class], r)
	}
	flush(-1)
}

func combine(starter *rune, r rune) bool {
	if norm.NFC.PropertiesString(string(r)).BoundaryBefore() {
		return false
	}
	pair := norm.NFC.String(string([]rune{*starter, r}))
	composite, size := utf8.DecodeRuneInString(pair)
	if size != len(pair) {
		return false
	}
	*starter = composite
	return true
}
