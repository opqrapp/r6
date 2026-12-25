package main

import (
	"crypto/subtle"
	"encoding/json/v2"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

const (
	maxPayload = 64 << 20
	maxAsset   = 128 << 20
)

var (
	uuid        = regexp.MustCompile(`^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$`)
	hash        = regexp.MustCompile(`^[0-9a-f]{64}$`)
	errInvalid  = errors.New("invalid")
	errTooLarge = errors.New("too-large")
	errConflict = errors.New("conflict")
	errMissing  = errors.New("missing-asset")
)

type server struct {
	root      string
	mu        sync.Mutex
	waiters   map[string]*watch
	transfers chan struct{}
}

func main() {
	addr := flag.String("addr", "127.0.0.1:8787", "listen address")
	data := flag.String("data", "r6-data", "workspace directory")
	worktree := flag.Bool("worktree", false, "serve a private loopback address until stdin closes")
	flag.Parse()
	handler, err := newHandler(*data, os.Getenv("R6_SYNC_TOKEN"))
	if err != nil {
		log.Fatal(err)
	}
	httpServer := &http.Server{
		Handler: handler, ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout: 5 * time.Minute, WriteTimeout: 6 * time.Minute,
		IdleTimeout: time.Minute, MaxHeaderBytes: 16 << 10,
	}
	if *worktree {
		if err := serveWorktree(httpServer, *data, os.Stdin, os.Stdout); err != nil {
			log.Fatal(err)
		}
		return
	}
	listener, err := net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("http://%s\n", listener.Addr())
	log.Fatal(httpServer.Serve(listener))
}

func newHandler(root, token string) (http.Handler, error) {
	if token == "" || len(token) > 4096 || strings.IndexFunc(token, func(r rune) bool { return r < 33 || r > 126 }) >= 0 {
		return nil, errors.New("set R6_SYNC_TOKEN to a non-empty ASCII token without whitespace")
	}
	root, err := filepath.Abs(root)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(root, 0700); err != nil {
		return nil, err
	}
	s := &server{root: root, waiters: make(map[string]*watch), transfers: make(chan struct{}, 4)}
	mux := http.NewServeMux()
	const prefix = "/v1/workspaces/{workspace}/"
	mux.HandleFunc("HEAD "+prefix+"changes", s.head)
	mux.HandleFunc("GET "+prefix+"changes", s.pull)
	mux.HandleFunc("POST "+prefix+"changes", s.push)
	mux.HandleFunc("GET "+prefix+"assets/{hash}", s.download)
	mux.HandleFunc("PUT "+prefix+"assets/{hash}", s.upload)
	auth := []byte("Bearer " + token)
	// Idle long polls never hold a database connection.
	active := make(chan struct{}, 128)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), auth) != 1 {
			w.Header().Set("WWW-Authenticate", "Bearer")
			fail(w, http.StatusUnauthorized, "unauthorized")
			return
		}
		select {
		case active <- struct{}{}:
			defer func() { <-active }()
		default:
			fail(w, http.StatusServiceUnavailable, "busy")
			return
		}
		mux.ServeHTTP(w, r)
	}), nil
}

func (s *server) directory(w http.ResponseWriter, r *http.Request) string {
	ws := r.PathValue("workspace")
	if !uuid.MatchString(ws) {
		fault(w, errInvalid)
		return ""
	}
	return filepath.Join(s.root, ws)
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if err := json.MarshalWrite(w, value); err != nil {
		log.Printf("response: %v", err)
	}
}

func fail(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]string{"error": code})
}

func fault(w http.ResponseWriter, err error) {
	var tooLarge *http.MaxBytesError
	switch {
	case errors.As(err, &tooLarge), errors.Is(err, errTooLarge):
		fail(w, http.StatusRequestEntityTooLarge, "too-large")
	case errors.Is(err, errInvalid):
		fail(w, http.StatusBadRequest, errInvalid.Error())
	case errors.Is(err, errConflict), errors.Is(err, errMissing):
		fail(w, http.StatusConflict, err.Error())
	default:
		log.Printf("store: %v", err)
		fail(w, http.StatusInternalServerError, "internal")
	}
}
