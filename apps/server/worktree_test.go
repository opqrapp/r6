package main

import (
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

type worktreeReady chan string

func (ready worktreeReady) Write(p []byte) (int, error) {
	ready <- string(p)
	return len(p), nil
}

func TestWorktreeRestart(t *testing.T) {
	dir := t.TempDir()
	serverURL := ""
	for range 2 {
		input, parent := io.Pipe()
		t.Cleanup(func() { parent.Close() })
		ready := make(worktreeReady, 1)
		done := make(chan error, 1)
		handler, err := newHandler(dir, false)
		if err != nil {
			t.Fatal(err)
		}
		server := &http.Server{Handler: handler}
		go func() { done <- handler.serveWorktree(server, input, ready) }()
		select {
		case line := <-ready:
			url, ok := strings.CutSuffix(line, "\n")
			if !ok || !strings.HasPrefix(url, "http://127.0.0.1:") || (serverURL != "" && url != serverURL) {
				t.Fatalf("unexpected server address %q (previously %q)", line, serverURL)
			}
			serverURL = url
		case err := <-done:
			t.Fatalf("server exited before readiness: %v", err)
		case <-time.After(3 * time.Second):
			t.Fatal("no server address")
		}
		client := http.Client{Timeout: 3 * time.Second}
		response, err := client.Get(serverURL + changes)
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		if response.StatusCode != http.StatusUnauthorized {
			t.Fatalf("expected authentication, got %d", response.StatusCode)
		}
		err = handler.serveWorktree(&http.Server{}, strings.NewReader(""), io.Discard)
		if !errors.Is(err, syscall.EWOULDBLOCK) {
			t.Fatalf("expected exclusive server directory lock, got %v", err)
		}
		parent.Close()
		select {
		case err := <-done:
			if err != nil {
				t.Fatal(err)
			}
		case <-time.After(3 * time.Second):
			t.Fatal("server stayed alive after stdin closed")
		}
	}
}

func TestWorktreeDrainsRequestsBeforeClosingCatalog(t *testing.T) {
	h, err := newHandler(t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	input, parent := io.Pipe()
	defer parent.Close()
	ready := make(worktreeReady, 1)
	done := make(chan error, 1)
	upload := make(chan struct{})
	afterUpload := make(chan error, 1)
	server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/upload" {
			close(upload)
			_, _ = io.Copy(io.Discard, r.Body)
			// A canceled upload can still need the catalog for cleanup.
			_, err := h.catalog.Authenticate(t.Context(), testToken, time.Now())
			afterUpload <- err
			return
		}
		// Trigger EOF after accepting the profile request, before reading its account.
		parent.Close()
		select {
		case <-h.stopping:
			h.ServeHTTP(w, r)
		case <-r.Context().Done():
		}
	})}
	go func() { done <- h.serveWorktree(server, input, ready) }()
	var url string
	select {
	case address := <-ready:
		url = strings.TrimSpace(address)
	case err := <-done:
		t.Fatalf("server exited before readiness: %v", err)
	case <-time.After(3 * time.Second):
		t.Fatal("no server address")
	}
	profile := login(t, h, "a", testToken)
	conn, err := net.DialTimeout("tcp4", strings.TrimPrefix(url, "http://"), 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	// Deliberately leave the second byte unsent. Shutdown must interrupt the read.
	if _, err := io.WriteString(conn, "POST /upload HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\na"); err != nil {
		t.Fatal(err)
	}
	select {
	case <-upload:
	case <-time.After(3 * time.Second):
		t.Fatal("upload did not start")
	}
	req, err := http.NewRequest("GET", url+"/v1/me?sharing=1", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+testToken)
	client := http.Client{Timeout: 3 * time.Second}
	response, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	body, err := io.ReadAll(response.Body)
	if err != nil || response.StatusCode != http.StatusOK || !strings.Contains(string(body), profile.UserID) {
		t.Fatalf("profile during shutdown: status %d, error %v", response.StatusCode, err)
	}
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("server did not finish shutdown")
	}
	select {
	case err := <-afterUpload:
		if err != nil {
			t.Fatalf("catalog unavailable during cleanup: %v", err)
		}
	default:
		t.Fatal("catalog closed before upload cleanup")
	}
}

func TestWorktreeRejectsPortChanges(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, ws), 0700); err != nil {
		t.Fatal(err)
	}
	busy, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer busy.Close()
	handler, err := newHandler(dir, false)
	if err != nil {
		t.Fatal(err)
	}
	port := filepath.Join(dir, "port")
	for _, value := range []string{"", "0", "8787", "65536", "12345extra", strconv.Itoa(busy.Addr().(*net.TCPAddr).Port)} {
		if value != "" {
			if err := os.WriteFile(port, []byte(value), 0600); err != nil {
				t.Fatal(err)
			}
		}
		var output strings.Builder
		err := handler.serveWorktree(&http.Server{}, strings.NewReader(""), &output)
		if err == nil || output.Len() > 0 {
			t.Fatalf("silently replaced missing, invalid or occupied port %q", value)
		}
	}
}
