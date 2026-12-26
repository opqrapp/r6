package main

import (
	"encoding/json/v2"
	"fmt"
	"strconv"
)

func legacyRank(position int64) string {
	return fmt.Sprintf("8%016x8", position)
}

// Keep both raw fields until validation so an explicit null cannot hide a second key.
func (r row) orderKey() (string, bool) {
	if r.Position != nil {
		position, err := strconv.ParseInt(string(r.Position), 10, 64)
		if err != nil || position < 0 || r.Rank != nil {
			return "", false
		}
		return legacyRank(position), true
	}
	// Each of the 512 ASCII digits needs at most one JSON Unicode escape.
	const maxDigits = 512
	if len(r.Rank) > 2+6*maxDigits {
		return "", false
	}
	var rank string
	if json.Unmarshal(r.Rank, &rank) != nil || len(rank) == 0 || len(rank) > maxDigits || rank[len(rank)-1] == '0' {
		return "", false
	}
	for i := range len(rank) {
		b := rank[i]
		if !(b >= '0' && b <= '9' || b >= 'a' && b <= 'f') {
			return "", false
		}
	}
	return rank, true
}
