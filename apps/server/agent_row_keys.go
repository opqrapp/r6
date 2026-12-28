package main

import (
	"encoding/json/jsontext"
	"encoding/json/v2"
	"fmt"
	"math"
	"strconv"
	"strings"
)

// Swift's RowRank and CRDTSpan both order lowercase hexadecimal fractions.
// A unique suffix keeps a concurrent offline insertion in the same gap distinct.
func agentKeyPrefix(left, right string) (string, error) {
	const digits = "0123456789abcdef"
	if left != "" && right != "" && left >= right {
		return "", errConflict
	}
	id, err := newAgentID()
	if err != nil {
		return "", err
	}
	nonce := strings.ToLower(strings.ReplaceAll(id, "-", ""))
	if left == "" && right == "" {
		return "80000000" + nonce, nil
	}
	// Reserve consecutive head fractions for repeated prepends and appends.
	if left == "" || right == "" {
		edge := left + right
		head := edge[:min(8, len(edge))]
		value, err := strconv.ParseUint(head, 16, 32)
		if err != nil {
			return "", errInvalid
		}
		value <<= 4 * (8 - len(head))
		if left == "" && value > 0 {
			return fmt.Sprintf("%08x", value-1) + nonce, nil
		}
		if right == "" && value < math.MaxUint32 {
			return fmt.Sprintf("%08x", value+1) + nonce, nil
		}
	}
	bounded := right != ""
	var gap strings.Builder
	// Leave eight digits for a run index and one for the terminator.
	for i := 0; i < 512-9-len(nonce); i++ {
		lower, upper := 0, len(digits)
		if i < len(left) {
			lower = strings.IndexByte(digits, left[i])
		}
		if bounded {
			if i >= len(right) {
				return "", errConflict
			}
			upper = strings.IndexByte(digits, right[i])
		}
		if lower < 0 || upper < lower {
			return "", errInvalid
		}
		if upper-lower > 1 {
			gap.WriteByte(digits[(lower+upper)/2])
			return gap.String() + nonce, nil
		}
		gap.WriteByte(digits[lower])
		if lower < upper {
			bounded = false
		}
	}
	return "", errTooLarge
}

type agentSpan struct {
	Prefix string `json:"prefix"`
	Start  int64  `json:"start"`
	Count  int64  `json:"count"`
}

func (s agentSpan) key(index int64) string {
	return fmt.Sprintf("%s%08x8", s.Prefix, s.Start+index)
}

// Retain the IDs of all unchanged scalars and attachments. An absent CRDT
// represents the desktop's initial span. Never expand a run to individual IDs.
func editAgentSpans(raw jsontext.Value, total, start, end, inserted int64) (jsontext.Value, error) {
	if start < 0 || start > end || end > total || total > maxPayload || inserted < 0 || inserted > maxPayload {
		return nil, errInvalid
	}
	var spans []agentSpan
	if raw != nil {
		if err := json.Unmarshal(raw, &spans); err != nil {
			return nil, errInvalid
		}
	} else if total > 0 {
		spans = []agentSpan{{Prefix: "8", Count: total}}
	}
	var before, after []agentSpan
	var offset int64
	var next string
	for _, span := range spans {
		if span.Count <= 0 || span.Count > total-offset || span.Start < 0 || span.Start > (1<<32)-span.Count {
			return nil, errInvalid
		}
		stop := offset + span.Count
		if start > offset {
			before = append(before, agentSpan{span.Prefix, span.Start, min(start, stop) - offset})
		}
		if stop > start && next == "" {
			next = span.key(start - offset)
		}
		if stop > end {
			skip := max(end-offset, 0)
			after = append(after, agentSpan{span.Prefix, span.Start + skip, span.Count - skip})
		}
		offset = stop
	}
	if offset != total {
		return nil, errInvalid
	}
	if inserted > 0 {
		var previous string
		if len(before) > 0 {
			last := before[len(before)-1]
			previous = last.key(last.Count - 1)
		}
		// Replacements sort before the removed run, like CRDTSpan.inserting.
		prefix, err := agentKeyPrefix(previous, next)
		if err == errTooLarge && end > start {
			// Only the gap before a deleted atom was exhausted. Retry
			// between surviving neighbors without renumbering either.
			next = ""
			if len(after) > 0 {
				next = after[0].key(0)
			}
			prefix, err = agentKeyPrefix(previous, next)
		}
		if err != nil {
			return nil, err
		}
		before = append(before, agentSpan{prefix, (math.MaxUint32 - inserted) / 2, inserted})
	}
	if len(before)+len(after) > 1<<18 {
		return nil, errTooLarge
	}
	return json.Marshal(append(before, after...))
}
