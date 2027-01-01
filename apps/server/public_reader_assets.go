package main

import (
	"bytes"
	"database/sql"
	"io"
	"mime"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode"
)

func publicFileName(p part) string {
	if p.Name == nil || len(*p.Name) > 512 {
		return "첨부 파일"
	}
	name := strings.TrimSpace(strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || r == '/' || r == '\\' {
			return '_'
		}
		return r
	}, *p.Name))
	if name == "" || name == "." || name == ".." {
		return "첨부 파일"
	}
	return name
}

// Resolve the exact position in the current publication. Never accept a storage
// hash from a reader or let old URLs point at a replacement in the same row.
func requestedAttachment(r *http.Request, snapshot publicationSnapshot) (part, publicationFile, bool) {
	row, err := strconv.Atoi(r.PathValue("row"))
	if err != nil || row < 0 || row >= len(snapshot.Rows) || r.PathValue("source") != snapshot.Source {
		return part{}, publicationFile{}, false
	}
	content := snapshot.Rows[row].Content
	index, err := strconv.Atoi(r.PathValue("part"))
	if err != nil || index < 0 || index >= len(content) {
		return part{}, publicationFile{}, false
	}
	p := content[index]
	if (p.Type != "image" && p.Type != "file" && p.Type != "audio") || p.Asset == nil || !hash.MatchString(*p.Asset) {
		return part{}, publicationFile{}, false
	}
	item, ok := snapshot.Files[*p.Asset]
	return p, item, ok && item.Size >= 0 && item.Size <= maxAsset
}

func (s *server) publicAttachment(w http.ResponseWriter, r *http.Request, page publicPage) {
	p, item, ok := requestedAttachment(r, page.Snapshot)
	if !ok {
		readerFault(w, r, sql.ErrNoRows)
		return
	}
	var content io.ReadSeeker
	if item.Bytes != nil || item.Size == 0 {
		if int64(len(item.Bytes)) != item.Size {
			readerFault(w, r, errMissing)
			return
		}
		content = bytes.NewReader(item.Bytes)
	} else {
		digest := *p.Asset
		if !hash.MatchString(digest) || item.PrivateScope != "" && !hash.MatchString(item.PrivateScope) {
			readerFault(w, r, errInvalid)
			return
		}
		key, path := workspaceKey(filepath.Base(page.Dir), digest), filepath.Join(page.Dir, "assets", digest)
		if item.PrivateScope != "" {
			key, path = privateAssetPaths(page.Dir, item.PrivateScope, digest)
		}
		file, err := s.openCommitted(key, path, item.Size)
		if handled, repairErr := s.repairPending(r.Context(), err); handled {
			if repairErr != nil {
				readerFault(w, r, repairErr)
				return
			}
			file, err = openVerified(path, item.Size)
		}
		if err != nil {
			readerFault(w, r, err)
			return
		}
		defer file.Close()
		// A slow repair may outlive the link, the password or this edition.
		token := r.PathValue("token")
		latest, err := s.publicPage(r.Context(), token, false)
		if err != nil {
			readerFault(w, r, err)
			return
		}
		if latest.Version != page.Version || latest.Dir != page.Dir || !readerAuthorized(r, token, latest.Password) ||
			latest.ExpiresAt != 0 && latest.ExpiresAt <= time.Now().Unix() {
			readerFault(w, r, sql.ErrNoRows)
			return
		}
		content = file
	}
	if r.URL.RawQuery == "preview=1" {
		format := publicImageFormat(content)
		if p.Type != "image" || format == "" {
			readerFault(w, r, sql.ErrNoRows)
			return
		}
		w.Header().Set("Content-Type", format)
		w.Header().Set("Content-Disposition", "inline")
	} else {
		w.Header().Set("Content-Type", "application/octet-stream")
		name := mime.FormatMediaType("attachment", map[string]string{"filename": publicFileName(p)})
		w.Header().Set("Content-Disposition", name)
	}
	if r.Method == http.MethodGet {
		s.transfers.Add(1)
		defer s.transfers.Add(-1)
	}
	http.ServeContent(w, r, "", time.Time{}, content)
}

// A writer's declared type is not evidence that a file is safe to display.
func publicImageFormat(content io.ReadSeeker) string {
	var header [512]byte
	n, err := io.ReadFull(content, header[:])
	if err != nil && err != io.ErrUnexpectedEOF {
		return ""
	}
	if _, err := content.Seek(0, io.SeekStart); err != nil {
		return ""
	}
	format := http.DetectContentType(header[:n])
	switch format {
	case "image/png", "image/jpeg", "image/gif", "image/webp":
		return format
	}
	return ""
}
