package main

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json/v2"
	"strconv"
	"strings"

	"r6/server/internal/catalog"
)

// Reserve space for the object envelope, cursor and separators. Measure the
// actual wire encoding, including escaped characters and multibyte names.
const archivePageBudget = (2 << 20) - 256

// Bind the cursor to every visible record, the account, the action and the
// boundary. Recompute under the same access checks on each page. Only the
// requested page is retained, even if the archive exceeds the active tree limit.
func (s *server) archivePage(ctx context.Context, user string, in archiveRequest) (archiveResponse, error) {
	var out archiveResponse
	var offset int
	if in.After != "" {
		raw, digest, ok := strings.Cut(in.After, ".")
		n, err := strconv.Atoi(raw)
		if !ok || err != nil || n <= 0 || !hash.MatchString(digest) {
			return out, errInvalid
		}
		offset = n
	}
	h := sha256.New()
	h.Write([]byte(user + "\n" + string(in.Action) + "\n"))
	seen, remaining := 0, archivePageBudget
	more := false
	err := s.listArchive(ctx, user, in.Action, func(item archiveItem) error {
		raw, err := json.Marshal(item)
		if err != nil {
			return err
		}
		// A legacy title may have used the entire row budget before impact
		// metadata existed. Preserve the title and permission information.
		if len(raw)+1 > archivePageBudget && item.ImpactKnown {
			item.Path = ""
			item.Detail = archiveTitle(item.Detail)
			raw, err = json.Marshal(item)
			if err != nil {
				return err
			}
		}
		h.Write(raw)
		seen++
		if seen <= offset || more {
			return nil
		}
		size := len(raw) + 1
		if size > archivePageBudget {
			return errTooLarge
		}
		if size > remaining {
			more = true
			return nil
		}
		remaining -= size
		out.Items = append(out.Items, item)
		return nil
	})
	if err != nil {
		return archiveResponse{}, err
	}
	snapshot := hex.EncodeToString(h.Sum(nil))
	cursor := func(n int) string {
		pos := strconv.Itoa(n)
		return pos + "." + contentHash([]byte(pos+":"+snapshot))
	}
	if in.After != "" && (offset >= seen || in.After != cursor(offset)) {
		return archiveResponse{}, errConflict
	}
	if more {
		out.Next = cursor(offset + len(out.Items))
	}
	return out, nil
}

func visitPrivateArchive(ctx context.Context, db *sql.DB, user string, ws catalog.Workspace, emit func(archiveItem) error) error {
	if ok, err := archiveTable(ctx, db, "private_tabs"); err != nil || !ok {
		return err
	}
	rows, err := db.QueryContext(ctx, `SELECT id,data FROM private_tabs
 WHERE workspace=? AND author=? AND data IS NOT NULL ORDER BY id`, ws.ID, user)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		var data sql.RawBytes
		if err := rows.Scan(&id, &data); err != nil {
			return err
		}
		// Private tabs may contain opaque legacy bytes. Project metadata only.
		var meta struct {
			Name     string `json:"name"`
			Archived string `json:"archived"`
		}
		if json.Unmarshal(data, &meta) != nil || !uuid.MatchString(meta.Archived) || meta.Name == "" || len(meta.Name) > 1024 {
			continue
		}
		item := archiveItem{Workspace: ws.ID, Org: ws.OrganizationID, Kind: "document", ID: id,
			Name: meta.Name, Token: meta.Archived, Path: ws.Name, Detail: ws.Name, Count: 1, RestoreCount: 1}
		if err := emit(item); err != nil {
			return err
		}
	}
	return rows.Err()
}
