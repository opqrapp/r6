package main

import (
	"encoding/json/jsontext"
	"encoding/json/v2"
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
	Position *int64         `json:"position"`
	Content  jsontext.Value `json:"content"`
}

type part struct {
	Type    string  `json:"type"`
	Style   *int64  `json:"style"`
	Text    *string `json:"text"`
	Asset   *string `json:"asset_id"`
	File    *string `json:"file_id"`
	Name    *string `json:"name"`
	Width   *int64  `json:"width"`
	Caption *string `json:"caption"`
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

func (c change) valid(assets map[string]bool) bool {
	if !uuid.MatchString(c.ID) || !validID(c.Parent) || !validID(c.Base) ||
		c.Rows == nil || c.Removed == nil || strings.TrimSpace(c.Name) == "" ||
		c.Name == "." || c.Name == ".." || strings.ContainsAny(c.Name, "/\\") ||
		strings.IndexFunc(c.Name, func(r rune) bool { return unicode.IsControl(r) || unicode.Is(unicode.Cf, r) }) >= 0 {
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

func invalidText(r rune) bool {
	return r != '\t' && (unicode.IsControl(r) || r == 0x2028 || r == 0x2029)
}

func (p part) valid(index int, assets map[string]bool, files map[string]bool) bool {
	if p.Type == "style" {
		// Matches RowStyle in outline-swift. Normal rows omit this part.
		return index == 0 && p.Style != nil && *p.Style >= 1 && *p.Style <= 10 &&
			p == (part{Type: "style", Style: p.Style})
	}
	if p.Style != nil || (p.Width != nil && *p.Width <= 0) {
		return false
	}
	switch p.Type {
	case "text":
		return p.Text != nil && p.Asset == nil && p.File == nil && strings.IndexFunc(*p.Text, invalidText) < 0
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
	if !uuid.MatchString(r.ID) || !validID(r.Parent) || r.Position == nil || *r.Position < 0 {
		return false
	}
	var content []part
	if err := json.Unmarshal(r.Content, &content, json.RejectUnknownMembers(true)); err != nil || content == nil {
		return false
	}
	for index, p := range content {
		if !p.valid(index, assets, files) {
			return false
		}
	}
	return true
}
