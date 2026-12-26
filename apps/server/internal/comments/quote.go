package comments

import (
	"database/sql/driver"
	"encoding/json/v2"
	"errors"
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"github.com/clipperhouse/uax29/v2/graphemes"
	"golang.org/x/text/unicode/norm"
	"modernc.org/sqlite"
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
			return norm.NFC.String(text), nil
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

// Keep the original context's starting position while comparing in NFC.
// The recipient indexes the current, unmodified row in UTF-16.
func (s Segment) projectedStart(body, normalized string) int64 {
	start := *s.Start - utf16Units(s.Prefix)
	s.Prefix = norm.NFC.String(s.Prefix)
	s.Quote = norm.NFC.String(s.Quote)
	s.Suffix = norm.NFC.String(s.Suffix)
	if normalized == "" {
		normalized = body
	} else if start > 0 {
		start = normalizedOffset(body, start)
	}
	start += utf16Units(s.Prefix)
	s.Start = &start
	at := s.snapshotIndex(normalized)
	if at < 0 || !wholeGraphemes(normalized, at, at+len(s.Quote)) {
		return -1
	}
	if normalized == body {
		return utf16Units(body[:at])
	}
	var it norm.Iter
	it.InitString(norm.NFC, body)
	for !it.Done() && at > 0 {
		at -= len(it.Next())
	}
	if at != 0 {
		return -1
	}
	return utf16Units(body[:it.Pos()])
}

// Swift selections cannot split a Character, even if its first or last
// scalar is the only literal occurrence in the row.
func wholeGraphemes(body string, start, end int) bool {
	// Rows cannot contain CR, so adjacent ASCII bytes always break.
	boundary := func(i int) bool {
		return i == 0 || i == len(body) || body[i-1] < utf8.RuneSelf && body[i] < utf8.RuneSelf
	}
	if boundary(start) && boundary(end) {
		return true
	}
	it := graphemes.FromString(body)
	for it.Next() {
		if it.Start() < start && it.End() > start {
			return false
		}
		if it.End() >= end {
			return it.End() == end
		}
	}
	return false
}

// CommentSegment.capture limits neighbours to 16 Characters or 128 bytes.
func fullContext(text string) bool {
	it := graphemes.FromString(text)
	for range contextCharacters {
		if !it.Next() {
			return false
		}
	}
	return !it.Next()
}

// A bounded context can follow decomposed text outside the captured prefix.
// Walk normalization boundaries without building a per-character index.
func normalizedOffset(body string, offset int64) int64 {
	var it norm.Iter
	it.InitString(norm.NFC, body)
	var units int64
	for !it.Done() && offset > 0 {
		pos := it.Pos()
		units += utf16Units(string(it.Next()))
		offset -= utf16Units(body[pos:it.Pos()])
	}
	return units + offset
}

// Match the original neighbours before stripping them for a new reader.
// A bare quote at the old offset may now refer to a different occurrence.
func (s Segment) snapshotIndex(body string) int {
	remaining, pos := *s.Start, 0
	for remaining > 0 && pos < len(body) {
		r, n := utf8.DecodeRuneInString(body[pos:])
		remaining -= int64(utf16.RuneLen(r))
		pos += n
	}
	// A trimmed row can still identify the surviving occurrence when some
	// context remains on the shortened side (CommentSegment.trimmedMatch).
	right := s.Quote + s.Suffix
	full := s.Prefix + right
	tail := body[pos:]
	samePrefix := remaining == 0 && strings.HasSuffix(body[:pos], s.Prefix)
	if samePrefix && (strings.HasPrefix(tail, right) || (len(tail) > len(s.Quote) && strings.HasPrefix(right, tail))) {
		return pos
	}
	if len(body) > len(right) && len(body) < len(full) && strings.HasSuffix(full, body) &&
		*s.Start == utf16Units(s.Prefix) {
		return len(body) - len(right)
	}
	sameQuote := remaining == 0 && strings.HasPrefix(tail, s.Quote)
	if !sameQuote && samePrefix && (s.Prefix != "" || pos == 0) && s.joinedAtStart(tail) {
		return -1
	}
	if at := strings.Index(body, full); at >= 0 && at == strings.LastIndex(body, full) {
		return at + len(s.Prefix)
	}
	if s.shiftedDeletion(body, pos, sameQuote) {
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
		return max(before, after)
	}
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
	at := strings.Index(body, part)
	if at < 0 || at != strings.LastIndex(body, part) ||
		strings.Index(full, part) != strings.LastIndex(full, part) {
		return -1
	}
	return at
}

func (s Segment) joinedAtStart(tail string) bool {
	// A short suffix reaches the end of the row. Matching a space or
	// punctuation in the middle can just mean that it was inserted.
	if tail == s.Suffix {
		return true
	}
	rest, joined := strings.CutPrefix(tail, s.Suffix)
	if !joined || !fullContext(s.Suffix) {
		return false
	}
	// Pasting the entire suffix before an intact quote also joins the neighbours.
	after, shifted := strings.CutPrefix(rest, s.Quote)
	return !shifted || !strings.HasPrefix(after, s.Suffix)
}

// When a prior insertion also moved the deletion, a surviving quote can
// match one side somewhere else. Require a unique, complete side of context.
func (s Segment) shiftedDeletion(body string, pos int, sameQuote bool) bool {
	if s.Prefix == "" || s.Suffix == "" {
		return false
	}
	joined := s.Prefix + s.Suffix
	gap := strings.Index(body, joined)
	if gap < 0 || strings.LastIndex(body, joined) != gap {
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
	atEnd := gap+len(joined) == len(body)
	left := atEnd && *s.Start > utf16Units(s.Prefix) && uniqueContext(body, full, s.Prefix) >= 0
	right := fullContext(s.Suffix) && uniqueContext(body, full, s.Suffix) >= 0
	return left || right
}
