package comments

import (
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"
)

// Reordering marks cannot change the byte or UTF-16 count. Decompose
// a scalar at a time to avoid stream-safe joiners and a copy of the row.
func decomposedSize(nfd *norm.Iter, scalar string) (bytes int, units int64) {
	if len(scalar) == 1 {
		return 1, 1
	}
	nfd.InitString(norm.NFD, scalar)
	for !nfd.Done() {
		part := nfd.Next()
		bytes += len(part)
		units += utf16Units(string(part))
	}
	return bytes, units
}

func decomposedBytes(text string) int {
	var nfd norm.Iter
	size := 0
	for i, r := range text {
		length, _ := decomposedSize(&nfd, text[i:i+utf8.RuneLen(r)])
		size += length
	}
	return size
}

// A change before the captured prefix can shift its UTF-16 offset without
// changing any visible text. A mixed spelling can lie between the two
// canonical lengths. A deletion or two competing matches must stay redacted.
func (s quoteSearch) recomposedContext(right string) (int, bool) {
	if s.contextStart <= 0 || s.Prefix == "" {
		return -1, false
	}
	match := -1
	var composed, decomposed int64
	var nfd norm.Iter
	for i, r := range s.normalized {
		if composed > s.contextStart {
			break
		}
		if decomposed >= s.contextStart && strings.HasPrefix(s.normalized[i:], s.Prefix) {
			if at, decided := s.atPrefix(i+len(s.Prefix), right); decided {
				if at < 0 || match >= 0 {
					return -1, true
				}
				match = at
			}
		}
		composed += int64(utf16.RuneLen(r))
		_, units := decomposedSize(&nfd, s.normalized[i:i+utf8.RuneLen(r)])
		decomposed += units
	}
	return match, match >= 0
}
