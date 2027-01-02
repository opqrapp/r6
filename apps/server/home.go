package main

import (
	_ "embed"
	"net/http"
	"strconv"
)

//go:embed home/index.html
var homePage []byte

//go:embed home/app.png
var homeIcon []byte

func serveHome(w http.ResponseWriter, r *http.Request) bool {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		return false
	}
	var body []byte
	switch r.URL.Path {
	case "/", "/download":
		body = homePage
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; base-uri 'none'; frame-ancestors 'none'")
		w.Header().Set("Referrer-Policy", "no-referrer")
	case "/app.png":
		body = homeIcon
		w.Header().Set("Content-Type", "image/png")
	default:
		return false
	}
	w.Header().Set("Content-Length", strconv.Itoa(len(body)))
	if r.Method == http.MethodGet {
		w.Write(body)
	}
	return true
}
