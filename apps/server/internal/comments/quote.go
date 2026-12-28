package comments

import (
	"database/sql/driver"
	"encoding/json/v2"
	"errors"
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"github.com/clipperhouse/uax29/v2/graphemes"
	"modernc.org/sqlite"

	"r6/server/internal/canonical"
)

const contextCharacters = 16

// SQLite indexes Unicode code points, but comment offsets count UTF-16 units.
func init() {
	// The snapshot normalizes each quoted row once, even if several threads share it.
	sqlite.MustRegisterDeterministicScalarFunction("r6_quote_nfc", 1,
		func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
			text, ok := args[0].(string)
			if !ok {
				return nil, errors.New("invalid quote text")
			}
			return canonical.NFC(text), nil
		})
	sqlite.MustRegisterDeterministicScalarFunction("r6_quote_start", 3,
		func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
			body, text := args[0].(string)
			normalized, _ := args[1].(string)
			raw, object := args[2].(string)
			var segment Segment
			if !text || !object || json.Unmarshal([]byte(raw), &segment) != nil || segment.Start == nil {
				return nil, errors.New("invalid projected quote")
			}
			at := segment.projectedStart(body, normalized)
			if at < 0 {
				return nil, nil
			}
			return at, nil
		})
}

func utf16Units(text string) int64 {
	var n int64
	for _, r := range text {
		n += int64(utf16.RuneLen(r))
	}
	return n
}

type quoteSearch struct {
	Segment
	original, normalized string
	suffixBytes          int
	contextStart         int64
}

// Keep the original context's starting position while comparing in NFC.
func (s Segment) search(body, normalized string) quoteSearch {
	suffixBytes := len(s.Suffix)
	contextStart := *s.Start - utf16Units(s.Prefix)
	start := contextStart
	s.Prefix = canonical.NFC(s.Prefix)
	s.Quote = canonical.NFC(s.Quote)
	s.Suffix = canonical.NFC(s.Suffix)
	if normalized == "" {
		normalized = body
	} else if start > 0 {
		start = normalizedOffset(body, normalized, start)
	}
	start += utf16Units(s.Prefix)
	s.Start = &start
	return quoteSearch{s, body, normalized, suffixBytes, contextStart}
}

// The recipient indexes the current, unmodified row in UTF-16.
func (s Segment) projectedStart(body, normalized string) int64 {
	search := s.search(body, normalized)
	at := search.originalIndex(search.snapshotIndex())
	if at < 0 {
		return -1
	}
	return utf16Units(body[:at])
}

// ByteRange uses the same conservative match as a new document invitation.
// Return both original byte offsets because NFC can shorten the quote itself.
func (s Segment) ByteRange(body string) (int, int, bool) {
	if s.Start == nil || *s.Start < 0 || *s.Start > 64<<20 || s.Quote == "" {
		return 0, 0, false
	}
	search := s.search(body, canonical.NFC(body))
	at := search.snapshotIndex()
	if at < 0 {
		return 0, 0, false
	}
	start, end := search.originalIndex(at), search.originalIndex(at+len(search.Quote))
	return start, end, start >= 0 && end > start && end <= len(body) && canonical.NFC(body[start:end]) == search.Quote
}

func (s quoteSearch) originalIndex(at int) int {
	if at < 0 || s.normalized == s.original {
		return at
	}
	// NFC preserves grapheme boundaries. A single normalization segment
	// can span two characters, such as a tab followed by a combining mark.
	original := graphemes.FromString(s.original)
	normalized := graphemes.FromString(s.normalized)
	for at > 0 && normalized.Next() && original.Next() {
		at -= len(normalized.Value())
	}
	if at != 0 {
		return -1
	}
	return original.End()
}

// A cursor checks successive byte offsets without rescanning the row.
func boundaries(body string) func(int) bool {
	it := graphemes.FromString(body)
	return func(i int) bool {
		// Rows cannot contain CR, so adjacent ASCII bytes always break.
		if i == 0 || i == len(body) || body[i-1] < utf8.RuneSelf && body[i] < utf8.RuneSelf {
			return true
		}
		for it.End() < i && it.Next() {
		}
		return it.End() == i
	}
}

func wholeGraphemes(body string, offsets ...int) bool {
	boundary := boundaries(body)
	for _, offset := range offsets {
		if !boundary(offset) {
			return false
		}
	}
	return true
}

func fullContext(text string) bool {
	it := graphemes.FromString(text)
	for range contextCharacters {
		if !it.Next() {
			return false
		}
	}
	return !it.Next()
}

// Capture stops at 16 characters or before the next whole character would
// exceed 128 bytes. Measure both parts before NFC shortens decomposed text.
func (s quoteSearch) fullSuffix(end int) bool {
	if s.Suffix == "" {
		return false
	}
	if s.suffixBytes == contextBytes || fullContext(s.Suffix) {
		return true
	}
	index := s.originalIndex(end)
	if index < 0 {
		return false
	}
	next := graphemes.FromString(s.original[index:])
	if !next.Next() {
		return false
	}
	remaining := contextBytes - s.suffixBytes
	if next.End() > remaining {
		return true
	}
	// Only consider a decomposed next syllable if the matched suffix also shrank.
	if decomposedBytes(next.Value()) <= remaining {
		return false
	}
	start := s.originalIndex(end - len(s.Suffix))
	return start >= 0 && index-start < s.suffixBytes
}

// A bounded context can follow decomposed text outside the captured prefix.
// Walk corresponding graphemes without building a per-character index.
func normalizedOffset(body, normalized string, offset int64) int64 {
	original := graphemes.FromString(body)
	composed := graphemes.FromString(normalized)
	var units int64
	for offset > 0 && original.Next() && composed.Next() {
		units += utf16Units(composed.Value())
		offset -= utf16Units(original.Value())
	}
	return units + offset
}

// Match the original neighbours before stripping them for a new reader.
// A bare quote at the old offset may now refer to a different occurrence.
func (s quoteSearch) snapshotIndex() int {
	body := s.normalized
	remaining, pos := *s.Start, 0
	for remaining > 0 && pos < len(body) {
		r, n := utf8.DecodeRuneInString(body[pos:])
		remaining -= int64(utf16.RuneLen(r))
		pos += n
	}
	right := s.Quote + s.Suffix
	samePrefix := remaining == 0 && strings.HasSuffix(body[:pos], s.Prefix)
	return s.movedIndex(right, pos, samePrefix, remaining == 0)
}

func (s quoteSearch) movedIndex(right string, pos int, samePrefix, aligned bool) int {
	body := s.normalized
	full := s.Prefix + right
	// A trimmed or one-sided match still needs both quote boundaries checked.
	checked := func(at int) int {
		if !wholeGraphemes(body, at, at+len(s.Quote)) {
			return -1
		}
		return at
	}
	tail := body[pos:]
	// A trimmed row can still identify the surviving occurrence when some
	// context remains on the shortened side (CommentSegment.trimmedMatch).
	if samePrefix && len(tail) > len(s.Quote) && len(tail) < len(right) && strings.HasPrefix(right, tail) {
		return checked(pos)
	}
	if len(body) > len(right) && len(body) < len(full) && strings.HasSuffix(full, body) &&
		*s.Start == utf16Units(s.Prefix) {
		return checked(len(body) - len(right))
	}
	if samePrefix {
		if at, decided := s.atPrefix(pos, right); decided {
			return at
		}
	}
	if at, found := s.recomposedContext(right); found {
		return at
	}
	if at := uniqueSnippet(body, full); at >= 0 {
		// The outer boundaries are known. Check the quote inside the matched window.
		if !wholeGraphemes(full, len(s.Prefix), len(s.Prefix)+len(s.Quote)) {
			return -1
		}
		return at + len(s.Prefix)
	}
	sameQuote := aligned && strings.HasPrefix(tail, s.Quote) && wholeGraphemes(body, pos, pos+len(s.Quote))
	if s.shiftedDeletion(pos, sameQuote) {
		return -1
	}
	// As in CommentSegment.match, accept one surviving side only if it
	// identifies the same occurrence in both the old context and the new row.
	before, after := -1, -1
	if s.Prefix != "" {
		if at := uniqueContext(body, full, s.Prefix+s.Quote); at >= 0 {
			before = at + len(s.Prefix)
		}
	}
	if s.Suffix != "" {
		after = uniqueContext(body, full, right)
	}
	switch {
	case before >= 0 && after >= 0 && before != after:
		return -1
	case before >= 0 || after >= 0:
		return checked(max(before, after))
	}
	// uniqueContext already verified both quote boundaries.
	at := uniqueContext(body, full, s.Quote)
	if at < 0 || s.neighboursTouch(body, full) {
		return -1
	}
	return at
}

// As in CommentSegment.match, before falling back to the quote alone,
// reject a copy elsewhere when the two original boundaries now meet.
func (s Segment) neighboursTouch(body, full string) bool {
	left := 0
	if s.Prefix != "" {
		at := uniqueContext(body, full, s.Prefix)
		if at < 0 {
			return false
		}
		left = at + len(s.Prefix)
	}
	if s.Suffix == "" {
		return left == len(body)
	}
	return left == uniqueContext(body, full, s.Suffix)
}

func uniqueContext(body, full, part string) int {
	at := uniqueSnippet(body, part)
	if at < 0 || uniqueSnippet(full, part) < 0 {
		return -1
	}
	return at
}

// A partial copy inside an emoji is not an alternative occurrence.
// Advance both boundaries independently so overlapping matches still count.
func uniqueSnippet(body, part string) int {
	first := strings.Index(body, part)
	if first < 0 {
		return -1
	}
	last := strings.LastIndex(body, part)
	if first == last {
		if wholeGraphemes(body, first, first+len(part)) {
			return first
		}
		return -1
	}
	left, right := boundaries(body), boundaries(body)
	match := -1
	for start := first; start <= last; {
		if left(start) && right(start+len(part)) {
			if match >= 0 {
				return -1
			}
			match = start
		}
		if start == last {
			break
		}
		start++
		start += strings.Index(body[start:], part) // last is still ahead.
	}
	return match
}

// The captured prefix ends at pos. Only an intact right side or an
// entire suffix pasted before it locates the quote unambiguously.
func (s quoteSearch) atPrefix(pos int, right string) (int, bool) {
	body := s.normalized
	begin := pos - len(s.Prefix)
	tail := body[pos:]
	if strings.HasPrefix(tail, right) && wholeGraphemes(body, begin, pos, pos+len(s.Quote), pos+len(right)) {
		return pos, true
	}
	rest, joined := strings.CutPrefix(tail, s.Suffix)
	if !joined || (s.Prefix == "" && pos != 0) {
		return -1, false
	}
	end := pos + len(s.Suffix)
	if !wholeGraphemes(body, begin, pos, end) {
		return -1, false
	}
	if s.Suffix != "" && strings.HasPrefix(rest, right) &&
		wholeGraphemes(body, end+len(s.Quote), end+len(right)) {
		return end, true
	}
	// A copy at the start of a complete suffix belongs to that suffix.
	// A shortened row can still keep a unique one-sided match.
	if s.fullSuffix(end) {
		return -1, true
	}
	if rest != "" || (strings.HasPrefix(tail, s.Quote) && !strings.Contains(body, s.Prefix+right)) {
		return -1, false
	}
	return -1, true
}

// When a prior insertion also moved the deletion, a surviving quote can
// match one side somewhere else. Only trust a unique gap with a complete side.
func (s quoteSearch) shiftedDeletion(pos int, sameQuote bool) bool {
	body := s.normalized
	if s.Prefix == "" || s.Suffix == "" {
		return false
	}
	joined := s.Prefix + s.Suffix
	gap := uniqueSnippet(body, joined)
	if gap < 0 {
		return false
	}
	// After a shift, the old offset may point into the surviving neighbours
	// themselves. Only a separate quote at that position protects the anchor.
	if sameQuote && (pos+len(s.Quote) <= gap || pos >= gap+len(joined)) {
		return false
	}
	full := s.Prefix + s.Quote + s.Suffix
	if strings.Contains(full, joined) || strings.Contains(body, full) {
		return false
	}
	end := gap + len(joined)
	// A suffix can overlap itself, or be pasted before a surviving quote.
	if s.fullSuffix(end) {
		return !strings.HasPrefix(body[end:], s.Quote+s.Suffix)
	}
	return end == len(body) && *s.Start > utf16Units(s.Prefix) && uniqueContext(body, full, s.Prefix) >= 0
}
