package main

import (
	"context"
	"encoding/json/v2"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	ws      = "00000000-0000-4000-8000-000000000001"
	other   = "00000000-0000-4000-8000-000000000002"
	prefix  = "/v1/workspaces/" + ws
	changes = prefix + "/changes"
	seed    = `{"workspace":"` + ws + `","operation":"` + ws + `","seed":true,"changes":[],"assets":[]}`
)

func call(h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.Header.Set("Authorization", "Bearer "+testToken)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func expect(t *testing.T, w *httptest.ResponseRecorder, status int) string {
	t.Helper()
	if w.Code != status {
		t.Fatalf("status %d, expected %d, got %.500s", w.Code, status, w.Body.String())
	}
	return w.Body.String()
}

func events(t *testing.T, h http.Handler, after int) page {
	t.Helper()
	path := fmt.Sprintf("%s?after=%d", changes, after)
	raw := expect(t, call(h, "GET", path, ""), 200)
	var batch page
	if err := json.Unmarshal([]byte(raw), &batch); err != nil || batch.Events == nil || !batch.SupportsCRDT {
		t.Fatalf("invalid page %s (%v)", raw, err)
	}
	return batch
}

func TestAuthorizationAndIsolation(t *testing.T) {
	dir := t.TempDir()
	for _, invalid := range []string{"", " ", "x\n", strings.Repeat("a", 4097)} {
		if validToken(invalid) {
			t.Fatal("accepted invalid token")
		}
	}
	h := serve(t, dir)
	r := httptest.NewRequest("GET", changes, nil)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	expect(t, w, 401)
	for _, bad := range []string{"?after=-1", "?after=x", "?wait=21", "?wait=-1", "?wait=1&wait=2"} {
		expect(t, call(h, "GET", changes+bad, ""), 400)
	}
	expect(t, call(h, "GET", "/v1/workspaces/invalid/changes", ""), 400)
	expect(t, call(h, "GET", changes+"?after=1", ""), 409)
	if len(events(t, h, 0).Events) != 0 {
		t.Fatal("unexpected events before seed")
	}
	expect(t, call(h, "POST", changes, seed), 200)
	otherPath := strings.Replace(changes, ws, other, 1)
	expect(t, call(h, "POST", otherPath, seed), 400)
	if raw := expect(t, call(h, "GET", otherPath, ""), 200); raw != `{"events":[],"hasMore":false,"supportsCRDT":true}` {
		t.Fatal(raw)
	}
	expect(t, call(h, "POST", otherPath, strings.Replace(seed, ws, other, 1)), 200)
}

func uid(n int) string {
	return fmt.Sprintf("A0000000-0000-4000-8000-%012d", n)
}

func op(n int, entries ...string) string {
	return fmt.Sprintf(`{"workspace":%q,"operation":%q,"seed":%t,"changes":[%s],"assets":[]}`,
		ws, uid(n), n == 1, strings.Join(entries, ","))
}

func folder(n int) string {
	return fmt.Sprintf(`{"id":%q,"kind":"folder","name":"새 폴더 %d","rows":[],"removed":[]}`, uid(n+100), n)
}

func TestHistoryAndReceiptAfterRestart(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	payload := "\n" + op(1, folder(1)) + " "
	expect(t, call(h, "POST", changes, op(2, folder(2))), 409)
	expect(t, call(h, "POST", changes, payload), 200)
	expect(t, call(h, "POST", changes, seed), 409)
	for i := 2; i <= 66; i++ {
		expect(t, call(h, "POST", changes, op(i, folder(i))), 200)
	}
	reopened := serve(t, dir)
	if raw := expect(t, call(reopened, "POST", changes, payload), 200); raw != `{"seq":1}` {
		t.Fatal(raw)
	}
	expect(t, call(reopened, "POST", changes, strings.TrimSpace(payload)), 409)
	batch := events(t, reopened, 0)
	if len(batch.Events) != 64 || !batch.HasMore || batch.Events[0].Payload != payload ||
		batch.Events[0].Digest != checksum(payload) {
		t.Fatal("page or exact payload changed")
	}
	batch = events(t, reopened, 64)
	if len(batch.Events) != 2 || batch.Events[0].Seq != 65 || batch.Events[1].Seq != 66 || batch.HasMore {
		t.Fatal(batch)
	}
	db, err := openDB(t.Context(), filepath.Join(dir, "v2", ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var count int
	if err := db.QueryRow("SELECT count(*) FROM entries").Scan(&count); err != nil || count != 66 {
		t.Fatal(count, err)
	}
}

func TestLongPollAndConcurrentSeed(t *testing.T) {
	h := serve(t, t.TempDir())
	done := make(chan *httptest.ResponseRecorder, 1)
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	go func() {
		r := httptest.NewRequestWithContext(ctx, "GET", changes+"?wait=20", nil)
		r.Header.Set("Authorization", "Bearer "+testToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		done <- w
	}()
	select {
	case <-done:
		t.Fatal("returned before a change")
	case <-time.After(50 * time.Millisecond):
	}
	var wg sync.WaitGroup
	results := make(chan int, 2)
	for _, body := range []string{seed, op(1, folder(1))} {
		wg.Go(func() { results <- call(h, "POST", changes, body).Code })
	}
	wg.Wait()
	one, two := <-results, <-results
	if !((one == 200 && two == 409) || (two == 200 && one == 409)) {
		t.Fatal(one, two)
	}
	select {
	case w := <-done:
		if !strings.Contains(expect(t, w, 200), `"seq":1`) {
			t.Fatal("missing committed event")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("waiting request was not notified")
	}
}

func TestHeadChecksCommittedEventsOnly(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("HEAD", changes, nil))
	expect(t, w, 401)
	expect(t, call(h, "HEAD", changes, ""), 404)
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum("file"), "file"), 204)
	expect(t, call(h, "HEAD", changes, ""), 404)
	expect(t, call(h, "POST", changes, op(2, folder(2))), 409)
	expect(t, call(h, "HEAD", changes, ""), 404)
	expect(t, call(h, "POST", changes, seed), 200)
	reopened := serve(t, dir)
	if raw := expect(t, call(reopened, "HEAD", changes, ""), 204); raw != "" {
		t.Fatal("HEAD unexpectedly returned an event body")
	}
	expect(t, call(reopened, "HEAD", strings.Replace(changes, ws, other, 1), ""), 404)
}

func TestCanceledPollChecks(t *testing.T) {
	h := serve(t, t.TempDir())
	user := login(t, h, "a", testToken)
	ctx, cancel := context.WithCancel(withUser(t.Context(), user.UserID))
	cancel()
	for _, query := range []struct{ method, path string }{
		{"GET", changes + "?wait=20"},
		{"GET", commentsPath + "?wait=20"},
		{"HEAD", changes},
	} {
		r := httptest.NewRequestWithContext(ctx, query.method, query.path, nil)
		r.Header.Set("Authorization", "Bearer "+testToken)
		r.SetPathValue("workspace", ws)
		w := httptest.NewRecorder()
		if h.recheck(w, r) {
			t.Fatal("canceled poll passed session check")
		}
		if _, ok := h.dataWorkspace(w, r); ok {
			t.Fatal("canceled poll passed workspace check")
		}
		if w.Body.Len() != 0 || w.Header().Get("Content-Type") != "" {
			t.Fatalf("attempted to respond to a disconnected reader: %s %s %d", query.method, query.path, w.Code)
		}
	}
}

func TestReadFaultPreservesOtherErrors(t *testing.T) {
	live := httptest.NewRequest("GET", changes+"?wait=20", nil)
	ctx, cancel := context.WithCancel(live.Context())
	cancel()
	for _, tc := range []struct {
		request *http.Request
		err     error
		status  int
	}{
		{live, context.Canceled, 500},
		{live.WithContext(ctx), errConflict, 409},
		{httptest.NewRequestWithContext(ctx, "POST", changes, nil), context.Canceled, 500},
	} {
		w := httptest.NewRecorder()
		readFault(w, tc.request, tc.err)
		expect(t, w, tc.status)
	}
}
