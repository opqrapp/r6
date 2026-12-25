package main

import (
	"context"
	"net"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"testing"
	"testing/synctest"
	"time"
)

func TestSocketActivationRequiresThisProcessAndOneListener(t *testing.T) {
	pid := strconv.Itoa(os.Getpid())
	for _, env := range [][2]string{{"0", "1"}, {pid, "0"}, {pid, "2"}} {
		t.Setenv("LISTEN_PID", env[0])
		t.Setenv("LISTEN_FDS", env[1])
		if listener, err := listen("127.0.0.1:0", true); err == nil {
			listener.Close()
			t.Fatalf("accepted LISTEN_PID=%s LISTEN_FDS=%s", env[0], env[1])
		}
	}
	original, err := listen("127.0.0.1:0", false)
	if err != nil {
		t.Fatal(err)
	}
	defer original.Close()
	file, err := original.(*net.TCPListener).File()
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	if listener, err := socketListener(file, "127.0.0.1:0"); err == nil {
		listener.Close()
		t.Fatal("accepted wrong port")
	}
	listener, err := socketListener(file, original.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	listener.Close()
}

func TestShutdownReleasesIdlePollsWithoutReacquiringSlots(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		h, err := newHandler(t.TempDir(), "secret")
		if err != nil {
			t.Fatal(err)
		}
		responses := make(chan *httptest.ResponseRecorder, 8)
		for range cap(responses) {
			go func() { responses <- call(h, "GET", changes+"?wait=20", "") }()
		}
		synctest.Wait()
		if len(responses) != 0 || len(h.slots) != 0 || h.transfers.Load() != 0 {
			t.Fatal("long polls did not enter idle state")
		}
		for range cap(h.slots) {
			h.slots <- struct{}{}
		}
		start := time.Now()
		close(h.stopping)
		for range cap(responses) {
			raw := expect(t, <-responses, 200)
			if raw != `{"events":[],"hasMore":false}` || !time.Now().Equal(start) {
				t.Fatalf("expected an immediate empty response, got %s", raw)
			}
		}
	})
}

func TestShutdownStillChecksTheFirstPage(t *testing.T) {
	h, err := newHandler(t.TempDir(), "secret")
	if err != nil {
		t.Fatal(err)
	}
	close(h.stopping)
	expect(t, call(h, "GET", changes+"?wait=20&after=1", ""), 409)
	expect(t, call(h, "POST", changes, seed), 200)
	if !strings.Contains(expect(t, call(h, "GET", changes+"?wait=20", ""), 200), `"seq":1`) {
		t.Fatal("shutdown hid a committed event")
	}
}

func TestSimultaneousPollExpiryIncludesInitialSlotWait(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		h, err := newHandler(t.TempDir(), "secret")
		if err != nil {
			t.Fatal(err)
		}
		for range cap(h.slots) {
			h.slots <- struct{}{}
		}
		start := time.Now()
		responses := make(chan *httptest.ResponseRecorder, 8)
		for range cap(responses) {
			go func() { responses <- call(h, "GET", changes+"?wait=20", "") }()
		}
		time.Sleep(500 * time.Millisecond)
		for range cap(h.slots) {
			h.release()
		}
		for range cap(responses) {
			raw := expect(t, <-responses, 200)
			if raw != `{"events":[],"hasMore":false}` || time.Since(start) != 20*time.Second {
				t.Fatalf("unexpected response %s after %s", raw, time.Since(start))
			}
		}
	})
}

func TestSlotWaitIsBoundedAndCancelable(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		h := &server{slots: make(chan struct{}, 1)}
		h.slots <- struct{}{}
		r := httptest.NewRequest("GET", changes, nil)
		w := httptest.NewRecorder()
		result := make(chan bool, 1)
		go func() { result <- h.reserve(w, r) }()
		time.Sleep(100 * time.Millisecond)
		h.release()
		if !<-result {
			t.Fatal("short burst did not wait for a slot")
		}
		start := time.Now()
		ctx, cancel := context.WithCancel(t.Context())
		cancel()
		if h.reserve(w, r.WithContext(ctx)) || !time.Now().Equal(start) {
			t.Fatal("canceled request waited for a slot")
		}
		if h.reserve(w, r) || time.Since(start) != time.Second {
			t.Fatal("expected bounded wait on sustained overload")
		}
		expect(t, w, 503)
	})
}

type transferProbe struct {
	*httptest.ResponseRecorder
	check func()
}

func (w transferProbe) WriteHeader(code int) {
	w.check()
	w.ResponseRecorder.WriteHeader(code)
}

func TestTransferProbeCountsOnlyActiveBodies(t *testing.T) {
	h := serve(t, t.TempDir())
	const header = "X-R6-Transfer-Active"
	unauthorized := httptest.NewRecorder()
	h.ServeHTTP(unauthorized, httptest.NewRequest("HEAD", changes, nil))
	expect(t, unauthorized, 401)
	if unauthorized.Header().Get(header) != "" {
		t.Fatal("unauthenticated probe exposed transfer activity")
	}
	check := func(want string) {
		t.Helper()
		if got := call(h, "HEAD", changes, "").Header().Get(header); got != want {
			t.Fatalf("transfer activity %q, want %q", got, want)
		}
	}
	asset := prefix + "/assets/" + checksum("data")
	for _, tc := range []struct {
		method, path, body, active string
		status                     int
	}{
		{"GET", changes, "", "0", 200},
		{"PUT", asset, "data", "1", 204},
		{"HEAD", asset, "", "0", 200},
		{"GET", asset, "", "1", 200},
		{"POST", changes, seed, "1", 200},
		{"GET", changes, "", "1", 200},
	} {
		r := httptest.NewRequest(tc.method, tc.path, strings.NewReader(tc.body))
		r.Header.Set("Authorization", "Bearer secret")
		w := httptest.NewRecorder()
		checked := false
		h.ServeHTTP(transferProbe{w, func() {
			check(tc.active)
			checked = true
		}}, r)
		expect(t, w, tc.status)
		if !checked {
			t.Fatalf("missed probe during %s %s", tc.method, tc.path)
		}
		check("0")
	}
}
