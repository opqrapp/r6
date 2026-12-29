package main

import (
	"bufio"
	_ "embed"
	"html/template"
	"log"
	"net/http"
	"strconv"
	"time"
)

//go:embed public_reader.html
var readerHTML string

var readerPage = template.Must(template.New("reader").Funcs(template.FuncMap{
	"filename": publicFileName,
	"link":     func(p part) bool { return p.Href != nil && validInlineLink(*p.Href) },
	"marked":   func(p part, bit int64) bool { return p.Marks != nil && *p.Marks&bit != 0 },
}).Parse(readerHTML))

type readerView struct {
	Title, Published, Expiry, Assets, Message string
	Locked                                    bool
	Rows                                      []readerRow
}

type readerRow struct {
	Content []part
	Style   int64
	Depth   int
	Marker  string
}

func publicationView(token string, p publicPage) readerView {
	zone := time.FixedZone("KST", 9*60*60)
	date := func(sec int64) string { return time.Unix(sec, 0).In(zone).Format("2006. 01. 02. 15:04 MST") }
	view := readerView{
		Title: p.Snapshot.Title, Published: date(p.PublishedAt),
		Assets: "/p/" + token + "/assets/" + p.Snapshot.Source,
		Rows:   make([]readerRow, len(p.Snapshot.Rows)),
	}
	if p.ExpiresAt > 0 {
		view.Expiry = date(p.ExpiresAt)
	}
	// As in the desktop editor, only consecutive numbered siblings share a counter.
	var counts []int
	for i, row := range p.Snapshot.Rows {
		depth := min(max(row.Depth, 0), len(counts))
		if depth == len(counts) {
			counts = append(counts, 0)
		}
		counts = counts[:depth+1]
		entry := readerRow{Depth: depth, Content: row.Content}
		if len(row.Content) > 0 && row.Content[0].Style != nil {
			entry.Style = *row.Content[0].Style
		}
		if entry.Style == 8 {
			counts[depth]++
			entry.Marker = strconv.Itoa(counts[depth]) + "."
		} else {
			counts[depth] = 0
		}
		view.Rows[i] = entry
	}
	return view
}

func renderReader(w http.ResponseWriter, r *http.Request, status int, view readerView) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	if r.Method == http.MethodHead {
		return
	}
	out := bufio.NewWriter(w)
	err := readerPage.Execute(out, view)
	if err == nil {
		err = out.Flush()
	}
	if err != nil && r.Context().Err() == nil {
		log.Printf("render publication: %v", err)
	}
}
