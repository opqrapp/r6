package main

import (
	"encoding/base64"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// Exercise both wire formats through a real loopback HTTP connection. Only
// remote storage is a test double. Report actual body bytes, not Content-Length.
func TestPrivateAttachmentBandwidth(t *testing.T) {
	data := strings.Repeat("x", 64<<10)
	full := privateArchiveFixture(data)
	manifest := strings.Replace(full, base64.StdEncoding.EncodeToString([]byte(data)), "", 1)
	uploads := func(separate bool) uint64 {
		h := serve(t, t.TempDir())
		if separate {
			store := newMemoryObjects()
			store.report = h.traffic.remote
			h.objects = store
		}
		expect(t, call(h, "POST", changes, seed), 200)
		srv := httptest.NewServer(h)
		defer srv.Close()
		send := func(method, path, body string, status int) {
			r, err := http.NewRequestWithContext(t.Context(), method, srv.URL+path, strings.NewReader(body))
			if err != nil {
				t.Fatal(err)
			}
			r.Header.Set("Authorization", "Bearer "+testToken)
			resp, err := srv.Client().Do(r)
			if err != nil {
				t.Fatal(err)
			}
			defer resp.Body.Close()
			if _, err := io.Copy(io.Discard, resp.Body); err != nil {
				t.Fatal(err)
			}
			if resp.StatusCode != status {
				t.Fatalf("%s %s returned %d", method, path, resp.StatusCode)
			}
		}
		tab := tabsPath + "/" + uid(86)
		path := tab + "/assets/" + checksum(data)
		payload := full
		if separate {
			payload = manifest
			tab += "?assets=1"
		}
		for i := range 10 {
			if separate {
				if i == 0 {
					send("HEAD", path, "", 404)
					send("PUT", path, data, 204)
				} else {
					send("HEAD", path, "", 200)
				}
			}
			edited := strings.Replace(payload, "개인", fmt.Sprintf("메모%d", i), 1)
			send("POST", tab, tabChange(70, i, "write", edited), 200)
		}
		report := h.trafficReport()
		if separate && (report.Routes[objectPut].Sent != uint64(len(data)) || report.Routes[objectPut].Requests != 1) {
			t.Fatalf("unchanged file uploaded more than once: %+v", report)
		}
		if report.Peak == 0 || report.Active != 0 {
			t.Fatalf("invalid client activity: %+v", report)
		}
		return report.Routes[personalFile].Received + report.Routes[personalSnapshot].Received
	}
	inline, split := uploads(false), uploads(true)
	if split <= uint64(len(data)) || split >= inline/10 {
		t.Fatalf("unexpected traffic %d -> %d", inline, split)
	}
	t.Logf("10 edits, %d-byte file: client sent %d bytes inline, %d bytes separated, R2 PUT %d bytes", len(data), inline, split, len(data))
}
