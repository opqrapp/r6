package r2store

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"
)

const (
	workspace = "12345678-ABCD-1234-1234-123456789ABC"
	content   = "verified data"
	size      = int64(len(content))
	account   = "12345678901234567890123456789012"
)

var (
	digest     = fmt.Sprintf("%x", sha256.Sum256([]byte(content)))
	key        = "assets/" + workspace + "/" + digest
	privateKey = "private/" + workspace + "/" + digest + "/" + digest
)

func configure(t *testing.T) {
	t.Helper()
	t.Setenv("R6_ASSET_R2_ACCOUNT_ID", account)
	t.Setenv("R6_ASSET_R2_BUCKET", "attachments")
	t.Setenv("R6_ASSET_R2_ACCESS_KEY_ID", strings.Repeat("a", 32))
	t.Setenv("R6_ASSET_R2_SECRET_ACCESS_KEY", strings.Repeat("b", 64))
	t.Setenv("R2_BACKUP_BUCKET", "custom-backup")
}

func TestConfig(t *testing.T) {
	for _, name := range []string{"ACCOUNT_ID", "BUCKET", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY"} {
		t.Setenv("R6_ASSET_R2_"+name, "")
	}
	if s, err := Open(nil); s != nil || err != nil {
		t.Fatal("unexpected activation", err)
	}
	configure(t)
	for _, tc := range []struct{ name, value string }{
		{"ACCOUNT_ID", "bad@example.com"}, {"BUCKET", "r6-beta-backups"}, {"BUCKET", "r6-prod-backups"},
		{"BUCKET", "custom-backup"}, {"BUCKET", "a/b"}, {"ACCESS_KEY_ID", ""}, {"SECRET_ACCESS_KEY", "hidden"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("R6_ASSET_R2_"+tc.name, tc.value)
			if s, err := Open(nil); s != nil || err == nil || strings.Contains(err.Error(), "hidden") {
				t.Fatal("invalid configuration accepted or exposed")
			}
		})
	}
}

type measurement struct {
	method         string
	sent, received int64
	failed         bool
}

type testTransport func(*http.Request) (*http.Response, error)

func (f testTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func mock(t *testing.T, handler http.HandlerFunc) (*Store, *[]measurement) {
	t.Helper()
	configure(t)
	var reports []measurement
	store, err := Open(func(method string, sent, received int64, elapsed time.Duration, failed bool) {
		if elapsed <= 0 {
			t.Error("missing elapsed time")
		}
		reports = append(reports, measurement{method, sent, received, failed})
	})
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	target, err := url.Parse(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	transport := store.transport
	store.transport = testTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.Scheme != "https" || r.URL.Host != account+".r2.cloudflarestorage.com" ||
			!strings.HasPrefix(r.URL.Path, "/attachments/") || !strings.HasPrefix(r.Header.Get("Authorization"), "AWS4-HMAC-SHA256 ") {
			t.Error("unexpected R2 destination or signature")
		}
		req := r.Clone(r.Context())
		req.URL.Scheme, req.URL.Host = target.Scheme, target.Host
		return transport.RoundTrip(req)
	})
	return store, &reports
}

func TestRetryAndVerifyDuplicate(t *testing.T) {
	const conflict = "<Error><Code>PreconditionFailed</Code></Error>"
	const failure = "<Error><Code>InternalError</Code></Error>"
	attempts := 0
	store, reports := mock(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/attachments/"+privateKey {
			t.Error("wrong private path")
		}
		if r.Method == "GET" {
			io.WriteString(w, content)
			return
		}
		data, err := io.ReadAll(r.Body)
		if err != nil || string(data) != content || r.Header.Get("If-None-Match") != "*" || r.ContentLength != size {
			t.Error("unexpected conditional upload")
		}
		checksum := sha256.Sum256(data)
		if r.Header.Get("X-Amz-Checksum-Sha256") != base64.StdEncoding.EncodeToString(checksum[:]) {
			t.Error("missing or incorrect SHA-256 on conditional upload")
		}
		attempts++
		if attempts == 1 {
			w.WriteHeader(http.StatusInternalServerError)
			io.WriteString(w, failure)
			return
		}
		w.WriteHeader(http.StatusPreconditionFailed)
		io.WriteString(w, conflict)
	})
	if err := store.Put(t.Context(), privateKey, strings.NewReader(content), size, digest); err != nil {
		t.Fatal(err)
	}
	if len(*reports) != 2 || (*reports)[0] != (measurement{"GET", 0, size, false}) ||
		(*reports)[1] != (measurement{"PUT", size * 2, int64(len(conflict) + len(failure)), false}) {
		t.Fatal(*reports)
	}
}

func TestUploadAndRead(t *testing.T) {
	store, reports := mock(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "PUT" {
			io.Copy(io.Discard, r.Body)
			return
		}
		io.WriteString(w, content)
	})
	if err := store.Put(t.Context(), key, strings.NewReader(content), size, digest); err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if err := store.Get(t.Context(), key, &out, size, digest); err != nil || out.String() != content {
		t.Fatal(err)
	}
	if len(*reports) != 2 || (*reports)[0] != (measurement{"PUT", size, 0, false}) ||
		(*reports)[1] != (measurement{"GET", 0, size, false}) {
		t.Fatal(*reports)
	}
}

func TestReadFailures(t *testing.T) {
	for _, tc := range []struct {
		name    string
		status  int
		body    string
		missing bool
	}{
		{"wrong hash", 200, strings.Repeat("x", len(content)), false},
		{"too long", 200, content + strings.Repeat("x", 1024), false},
		{"too short", 200, "short", false},
		{"missing", 404, "<Error><Code>NoSuchKey</Code></Error>", true},
		{"bucket", 404, "<Error><Code>NoSuchBucket</Code></Error>", false},
		{"forbidden", 403, "<Error><Code>AccessDenied</Code><Message>hidden</Message></Error>", false},
		{"redirect", 307, "", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			store, reports := mock(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/attachments/"+key {
					t.Error("redirect followed")
				}
				w.Header().Set("Location", "/elsewhere")
				w.WriteHeader(tc.status)
				w.(http.Flusher).Flush()
				io.WriteString(w, tc.body)
			})
			var out bytes.Buffer
			err := store.Get(t.Context(), key, &out, size, digest)
			if err == nil || errors.Is(err, os.ErrNotExist) != tc.missing || strings.Contains(err.Error(), "hidden") ||
				int64(out.Len()) > size+1 {
				t.Fatal(err, out.Len())
			}
			if len(*reports) != 1 || !(*reports)[0].failed {
				t.Fatal(*reports)
			}
		})
	}
}

func TestDuplicateCorrupt(t *testing.T) {
	store, reports := mock(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "PUT" {
			w.WriteHeader(http.StatusPreconditionFailed)
			return
		}
		io.WriteString(w, strings.Repeat("x", len(content)))
	})
	if err := store.Put(t.Context(), key, strings.NewReader(content), size, digest); err == nil {
		t.Fatal("accepted corrupt duplicate")
	}
	if len(*reports) != 2 || !(*reports)[0].failed || !(*reports)[1].failed {
		t.Fatal(*reports)
	}
}

func TestRejectBeforeRequest(t *testing.T) {
	store, _ := mock(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected request") })
	for _, k := range []string{"../" + key, privateKey + "/x", "assets/../" + digest, strings.Replace(key, digest, strings.Repeat("0", 64), 1)} {
		if err := store.Get(t.Context(), k, io.Discard, size, digest); err == nil {
			t.Fatal("invalid key accepted")
		}
	}
	for _, n := range []int64{-1, maxSize + 1} {
		if err := store.Put(t.Context(), key, strings.NewReader(content), n, digest); err == nil {
			t.Fatal("invalid length accepted")
		}
	}
	for range cap(store.slots) {
		store.slots <- struct{}{}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if !errors.Is(store.Get(ctx, key, io.Discard, size, digest), context.Canceled) {
		t.Fatal("slot wait ignored cancellation")
	}
}

func TestEmptyAttachment(t *testing.T) {
	empty := fmt.Sprintf("%x", sha256.Sum256(nil))
	path := "assets/" + workspace + "/" + empty
	store, reports := mock(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut && r.Header.Get("X-Amz-Checksum-Sha256") != "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=" {
			t.Error("empty upload must include SHA-256")
		}
		if r.ContentLength != 0 {
			t.Errorf("unexpected length %d", r.ContentLength)
		}
	})
	if err := store.Put(t.Context(), path, strings.NewReader(""), 0, empty); err != nil {
		t.Fatal(err)
	}
	if err := store.Get(t.Context(), path, io.Discard, 0, empty); err != nil {
		t.Fatal(err)
	}
	if len(*reports) != 2 || (*reports)[0] != (measurement{"PUT", 0, 0, false}) ||
		(*reports)[1] != (measurement{"GET", 0, 0, false}) {
		t.Fatal(*reports)
	}
}

func TestChangedBodyCannotReplaceStagedChecksum(t *testing.T) {
	store, reports := mock(t, func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Error(err)
		}
		expected := sha256.Sum256([]byte(content))
		if r.Header.Get("X-Amz-Checksum-Sha256") != base64.StdEncoding.EncodeToString(expected[:]) {
			t.Error("PUT must use the digest verified before transmission")
		}
		if sha256.Sum256(body) != expected {
			w.WriteHeader(http.StatusBadRequest)
			io.WriteString(w, "<Error><Code>BadDigest</Code></Error>")
		}
	})
	changed := strings.Repeat("x", len(content))
	if err := store.Put(t.Context(), key, strings.NewReader(changed), size, digest); err == nil {
		t.Fatal("R2 checksum rejection lost")
	}
	if len(*reports) != 1 || !(*reports)[0].failed {
		t.Fatal(*reports)
	}
}
