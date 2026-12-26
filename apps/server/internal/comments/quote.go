package comments

import (
	"database/sql/driver"
	"encoding/json/v2"
	"errors"
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"modernc.org/sqlite"
)

const contextCharacters = 16

// SQLite indexes Unicode code points, but comment offsets count UTF-16 units.
func init() {
	sqlite.MustRegisterDeterministicScalarFunction("r6_quote_start", 2,
		func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
			body, text := args[0].(string)
			raw, object := args[1].(string)
			var segment Segment
			if !text || !object || json.Unmarshal([]byte(raw), &segment) != nil || segment.Start == nil {
				return nil, errors.New("invalid projected quote")
			}
			at := segment.snapshotIndex(body)
			if at < 0 {
				return nil, nil
			}
			// The row fits in the 64 MiB operation. Count units without allocating a second copy.
			var start int64
			for _, r := range body[:at] {
				start += int64(utf16.RuneLen(r))
			}
			return start, nil
		})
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
		*s.Start == int64(len(utf16.Encode([]rune(s.Prefix)))) {
		return len(body) - len(right)
	}
	sameQuote := remaining == 0 && strings.HasPrefix(tail, s.Quote)
	if !sameQuote && samePrefix && (s.Prefix != "" || pos == 0) && s.joinedAtStart(tail) {
		return -1
	}
	if at := strings.Index(body, full); at >= 0 && at == strings.LastIndex(body, full) {
		return at + len(s.Prefix)
	}
	if !sameQuote && s.shiftedDeletion(body) {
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
	default:
		return uniqueContext(body, full, s.Quote)
	}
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
	if !joined || utf8.RuneCountInString(s.Suffix) < contextCharacters {
		return false
	}
	// Emoji can occupy several scalars per character. If the entire
	// suffix was pasted in front of an intact quote, retain the quote.
	after, shifted := strings.CutPrefix(rest, s.Quote)
	return !shifted || !strings.HasPrefix(after, s.Suffix)
}

// When a prior insertion also moved the deletion, a surviving quote can
// match one side somewhere else. Require a unique, complete side of context.
func (s Segment) shiftedDeletion(body string) bool {
	if s.Prefix == "" || s.Suffix == "" {
		return false
	}
	joined := s.Prefix + s.Suffix
	gap := strings.Index(body, joined)
	if gap < 0 || strings.LastIndex(body, joined) != gap {
		return false
	}
	full := s.Prefix + s.Quote + s.Suffix
	if strings.Contains(full, joined) || strings.Contains(body, full) {
		return false
	}
	atEnd := gap+len(joined) == len(body)
	left := atEnd && *s.Start > int64(len(utf16.Encode([]rune(s.Prefix)))) && uniqueContext(body, full, s.Prefix) >= 0
	right := utf8.RuneCountInString(s.Suffix) >= contextCharacters && uniqueContext(body, full, s.Suffix) >= 0
	return left || right
}
