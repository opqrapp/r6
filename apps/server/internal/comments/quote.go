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
	sqlite.MustRegisterDeterministicScalarFunction("r6_quote_removed", 2,
		func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
			body, text := args[0].(string)
			raw, object := args[1].(string)
			var segment Segment
			if !text || !object || json.Unmarshal([]byte(raw), &segment) != nil || segment.Start == nil {
				return nil, errors.New("invalid projected quote")
			}
			if segment.removed(body) {
				return int64(1), nil
			}
			return int64(0), nil
		})
}

// Check the original neighbours before hiding them from a new reader. A
// surviving copy elsewhere in the row must not inherit a deleted citation.
func (s Segment) removed(body string) bool {
	remaining, pos := *s.Start, 0
	for remaining > 0 && pos < len(body) {
		r, n := utf8.DecodeRuneInString(body[pos:])
		remaining -= int64(utf16.RuneLen(r))
		pos += n
	}
	if remaining == 0 {
		tail := body[pos:]
		if strings.HasPrefix(tail, s.Quote) {
			return false
		}
		if (s.Prefix != "" || pos == 0) && strings.HasSuffix(body[:pos], s.Prefix) && s.joinedAtStart(tail) {
			return true
		}
	}
	return s.shiftedDeletion(body)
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
	unique := func(side string) bool {
		return strings.Index(body, side) == strings.LastIndex(body, side) &&
			strings.Index(full, side) == strings.LastIndex(full, side)
	}
	atEnd := gap+len(joined) == len(body)
	left := atEnd && *s.Start > int64(len(utf16.Encode([]rune(s.Prefix)))) && unique(s.Prefix)
	right := utf8.RuneCountInString(s.Suffix) >= contextCharacters && unique(s.Suffix)
	return left || right
}
