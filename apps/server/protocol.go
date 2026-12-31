package main

import (
	"encoding/json/jsontext"
	"encoding/json/v2"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"unicode"
)

type operation struct {
	Workspace string   `json:"workspace"`
	ID        string   `json:"operation"`
	Seed      *bool    `json:"seed"`
	Changes   []change `json:"changes"`
	Assets    []asset  `json:"assets"`
}

type asset struct {
	Hash   string `json:"hash"`
	Size   *int64 `json:"size"`
	Format string `json:"format"`
}

type change struct {
	ID      string   `json:"id"`
	Base    *string  `json:"base"`
	Kind    string   `json:"kind"`
	Parent  *string  `json:"parent"`
	Name    string   `json:"name"`
	Asset   *string  `json:"asset"`
	Rows    []row    `json:"rows"`
	Removed []string `json:"removed"`
}

type row struct {
	ID       string         `json:"id"`
	Parent   *string        `json:"parent"`
	Position jsontext.Value `json:"position,omitzero"`
	Rank     jsontext.Value `json:"rank,omitzero"`
	Content  jsontext.Value `json:"content"`
	CRDT     jsontext.Value `json:"crdt,omitzero"`
}

type part struct {
	Type     string  `json:"type"`
	Style    *int64  `json:"style"`
	Language *string `json:"language"`
	Text     *string `json:"text"`
	Marks    *int64  `json:"marks"`
	Href     *string `json:"href"`
	Asset    *string `json:"asset_id"`
	File     *string `json:"file_id"`
	Name     *string `json:"name"`
	Width    *int64  `json:"width"`
	Caption  *string `json:"caption"`
}

func parse(raw []byte, ws string) (operation, error) {
	var op operation
	if err := json.Unmarshal(raw, &op, json.RejectUnknownMembers(true)); err != nil {
		return op, errInvalid
	}
	if op.Workspace != ws || !uuid.MatchString(op.ID) || op.Seed == nil ||
		op.Assets == nil || op.Changes == nil || (!*op.Seed && len(op.Changes) == 0) {
		return op, errInvalid
	}
	assets := make(map[string]bool)
	for _, a := range op.Assets {
		if !hash.MatchString(a.Hash) || assets[a.Hash] || a.Size == nil ||
			*a.Size < 0 || len(a.Format) == 0 || len(a.Format) > 255 || strings.ContainsRune(a.Format, 0) {
			return op, errInvalid
		}
		if *a.Size > maxAsset {
			return op, errTooLarge
		}
		assets[a.Hash] = true
	}
	entries := make(map[string]bool)
	for _, c := range op.Changes {
		if entries[c.ID] || !c.valid(assets) || (*op.Seed && c.Base != nil) {
			return op, errInvalid
		}
		entries[c.ID] = true
	}
	return op, nil
}

func validID(id *string) bool {
	return id == nil || uuid.MatchString(*id)
}

func validEntryName(name string) bool {
	return strings.TrimSpace(name) != "" && name != "." && name != ".." && !strings.ContainsAny(name, "/\\") &&
		strings.IndexFunc(name, func(r rune) bool { return unicode.IsControl(r) || unicode.Is(unicode.Cf, r) }) < 0
}

func (c change) valid(assets map[string]bool) bool {
	if !uuid.MatchString(c.ID) || !validID(c.Parent) || !validID(c.Base) ||
		c.Rows == nil || c.Removed == nil || !validEntryName(c.Name) {
		return false
	}
	switch c.Kind {
	case "document":
		return c.Asset == nil
	case "folder":
		return c.Asset == nil && len(c.Rows) == 0 && len(c.Removed) == 0
	case "file":
		return c.Asset != nil && assets[*c.Asset] && len(c.Rows) == 0 && len(c.Removed) == 0
	default:
		return false
	}
}

const codeStyle = 11

var codeLanguageID = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,31}$`)

func validText(text string, code bool) bool {
	for _, r := range text {
		if r == '\t' || (code && r == '\n') {
			continue
		}
		if unicode.IsControl(r) || r == 0x2028 || r == 0x2029 {
			return false
		}
	}
	return true
}

// The desktop resolves these IDs against a device-local store. Paths and
// file URLs are never valid link targets in a workspace.
var localLinkReference = regexp.MustCompile(`^dotbeam-local:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func validInlineLink(raw string) bool {
	return localLinkReference.MatchString(raw) || validWebLink(raw)
}

func validWebLink(raw string) bool {
	if len(raw) > 2048 || strings.ContainsRune(raw, '\\') || strings.IndexFunc(raw, func(r rune) bool {
		return unicode.IsSpace(r) || unicode.IsControl(r)
	}) >= 0 {
		return false
	}
	// Parse permits unescaped percent signs in a query. The desktop URL
	// validator requires complete escapes in every component.
	if _, err := url.PathUnescape(raw); err != nil {
		return false
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Hostname() == "" ||
		u.User != nil || strings.HasSuffix(u.Host, ":") {
		return false
	}
	if port := u.Port(); port != "" {
		value, err := strconv.ParseUint(port, 10, 16)
		return err == nil && value != 0
	}
	return true
}

func (p part) valid(index int, code bool, assets map[string]bool, files map[string]bool) bool {
	if p.Type == "style" {
		// Matches the row style in packages/outline. Normal rows omit this part.
		return index == 0 && p.Style != nil && *p.Style >= 1 && *p.Style <= codeStyle &&
			(p.Language == nil || (*p.Style == codeStyle && codeLanguageID.MatchString(*p.Language))) &&
			p == (part{Type: "style", Style: p.Style, Language: p.Language})
	}
	if p.Style != nil || p.Language != nil || (p.Width != nil && *p.Width <= 0) {
		return false
	}
	if p.Marks != nil || p.Href != nil {
		if p.Type != "text" || p.Text == nil || *p.Text == "" ||
			(p.Marks != nil && (*p.Marks < 1 || *p.Marks > 31)) ||
			(p.Href != nil && !validInlineLink(*p.Href)) {
			return false
		}
	}
	switch p.Type {
	case "text":
		return p.Text != nil && p.Asset == nil && p.File == nil && validText(*p.Text, code)
	case "link":
		return p.File != nil && files[*p.File] && p.Text == nil && p.Asset == nil
	case "file", "image", "audio":
		if p.Asset == nil || p.Text != nil || p.File != nil {
			return false
		}
		if _, exists := assets[*p.Asset]; !exists {
			return false
		}
		assets[*p.Asset] = true
		return true
	default:
		return false
	}
}

func (r row) valid(assets map[string]bool, files map[string]bool) bool {
	if !uuid.MatchString(r.ID) || !validID(r.Parent) {
		return false
	}
	var content []part
	if err := json.Unmarshal(r.Content, &content, json.RejectUnknownMembers(true)); err != nil || content == nil {
		return false
	}
	code := false
	for index, p := range content {
		if !p.valid(index, code, assets, files) {
			return false
		}
		if p.Type == "style" {
			code = *p.Style == codeStyle
		}
	}
	return r.CRDT == nil || (r.Position == nil && validCRDT(r.CRDT, content))
}
