package main

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"math"
	"strings"
)

type archiveSummary struct {
	Roots   int
	Entries int
	Titles  []string
	Digest  string
}

func archiveTitle(name string) string {
	n := 0
	for i := range name {
		if n == 128 {
			return name[:i] + "…"
		}
		n++
	}
	return name
}

func archiveTitles(titles []string, total int) string {
	if len(titles) == 0 {
		return ""
	}
	names := strings.Join(titles, ", ")
	if total > len(titles) {
		names += fmt.Sprintf(" 외 %d개", total-len(titles))
	}
	return " (" + names + ")"
}

// Scan immutable snapshot digests in order. Only the first three titles
// cross the SQLite boundary; listing limits do not constrain this summary.
func summarizeArchive(ctx context.Context, db *sql.DB) (archiveSummary, error) {
	var result archiveSummary
	if ok, err := archiveTable(ctx, db, "archive_roots"); err != nil || !ok {
		return result, err
	}
	rows, err := db.QueryContext(ctx, `SELECT n,digest,CASE WHEN rowid IN
   (SELECT rowid FROM archive_roots ORDER BY rowid LIMIT 3) THEN substr(name,1,129) ELSE '' END
   FROM archive_roots ORDER BY rowid`)
	if err != nil {
		return result, err
	}
	defer rows.Close()
	h := sha256.New()
	for rows.Next() {
		var count int
		var name, digest string
		if err := rows.Scan(&count, &digest, &name); err != nil {
			return result, err
		}
		if !hash.MatchString(digest) || count < 1 || count > maxEntries || result.Entries > math.MaxInt-maxEntries-1-count {
			return result, errTooLarge
		}
		result.Entries += count
		result.Roots++
		if len(result.Titles) < 3 {
			result.Titles = append(result.Titles, archiveTitle(name))
		}
		h.Write([]byte(digest))
	}
	result.Digest = hex.EncodeToString(h.Sum(nil))
	return result, rows.Err()
}
