package main

import (
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// R6_TEST_MILLION=1 go test -run '^TestMillionSync$' -count=1 -v .
// Use only the public HTTP protocol. Every request is independently valid,
// and a second client can start at cursor zero after the entire upload.
func TestMillionSync(t *testing.T) {
	const chunk = 4096
	total := 1_000_000
	switch os.Getenv("R6_TEST_MILLION") {
	case "1":
	case "baseline":
		total = 249_999 // Leave one slot for the insert on the old server.
	default:
		t.Skip("requires a disposable ~1 GiB workspace")
	}
	root := t.TempDir()
	h := serve(t, root)
	s := httptest.NewServer(h)
	defer s.Close()
	attempt := 0
	send := func(client *http.Client, method, path, body string) []byte {
		t.Helper()
		r, err := http.NewRequestWithContext(t.Context(), method, s.URL+path, strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		r.Header.Set("Authorization", "Bearer "+testToken)
		resp, err := client.Do(r)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		raw, err := io.ReadAll(resp.Body)
		if err != nil || resp.StatusCode != http.StatusOK {
			t.Fatalf("HTTP %d on event %d %.300s %v", resp.StatusCode, attempt, raw, err)
		}
		return raw
	}
	write := s.Client()
	digests := []string{""}
	submit := func(rows string, removed ...int) {
		t.Helper()
		n := len(digests)
		attempt = n
		body := op(n, document(10, n-1, rows, removed...))
		got := send(write, "POST", changes, body)
		if string(got) != fmt.Sprintf(`{"seq":%d}`, n) {
			t.Fatalf("unexpected receipt %s", got)
		}
		digests = append(digests, contentHash([]byte(body)))
	}
	start := time.Now()
	text := strings.Repeat("다음 회의 준비", 5)
	for first := 0; first < total; first += chunk {
		var rows strings.Builder
		for i := first; i < min(total, first+chunk); i++ {
			if i > first {
				rows.WriteByte(',')
			}
			parent, marks := "", ""
			if i >= 2 && i < 102 {
				parent = `,"parent":"` + uid(10001) + `"`
			}
			if i%10 == 9 {
				marks = `,"marks":1`
			}
			fmt.Fprintf(&rows, `{"id":"%s","rank":"%s"%s,"content":[{"type":"text","text":"%s"%s}]}`,
				uid(i+10000), legacyRank(int64(i)), parent, text, marks)
		}
		submit(rows.String())
	}
	t.Logf("upload rows=%d events=%d including generation %v", total, len(digests)-1, time.Since(start))
	start = time.Now()
	submit(rankedLine(2000000, "e"))
	insert := time.Since(start)
	start = time.Now()
	submit("", 2000000)
	t.Logf("HTTP insert %v delete %v", insert, time.Since(start))
	read := &http.Client{Transport: &http.Transport{}}
	defer read.CloseIdleConnections()
	start = time.Now()
	cursor, requests := 0, 0
	for {
		var p page
		raw := send(read, "GET", fmt.Sprintf("%s?after=%d", changes, cursor), "")
		requests++
		if err := json.Unmarshal(raw, &p); err != nil || len(p.Events) == 0 {
			t.Fatalf("empty page after %d or error %v", cursor, err)
		}
		for _, e := range p.Events {
			cursor++
			if int(e.Seq) != cursor || cursor >= len(digests) || e.Digest != digests[cursor] || contentHash([]byte(e.Payload)) != e.Digest {
				t.Fatalf("receipt mismatch at %d", cursor)
			}
		}
		if !p.HasMore {
			break
		}
	}
	if cursor != len(digests)-1 {
		t.Fatal(cursor)
	}
	t.Logf("HTTP pull including digest checks requests=%d events=%d %v", requests, cursor, time.Since(start))
	db, err := openDB(t.Context(), filepath.Join(root, "v2", ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var count, children, marked int
	err = db.QueryRow(`SELECT count(*),count(parent),sum(content LIKE '%"marks":1%')
		FROM rows WHERE document=?1`, uid(10)).Scan(&count, &children, &marked)
	if err != nil || count != total || children != 100 || marked != total/10 {
		t.Fatal(count, children, marked, err)
	}
}
