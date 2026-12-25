package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
)

func checksum(data string) string {
	digest := sha256.Sum256([]byte(data))
	return hex.EncodeToString(digest[:])
}

func TestAssetIntegrityAndReferences(t *testing.T) {
	h := serve(t, t.TempDir())
	data := "한글\x00"
	id := checksum(data)
	path := prefix + "/assets/" + id
	file := fmt.Sprintf(`{"id":%q,"kind":"file","name":"첨부","asset":%q,"rows":[],"removed":[]}`, uid(3), id)
	body := strings.Replace(op(1, file), `"assets":[]`,
		fmt.Sprintf(`"assets":[{"hash":%q,"size":%d,"format":"application/octet-stream"}]`, id, len(data)), 1)
	expect(t, call(h, "POST", changes, body), 409)
	expect(t, call(h, "PUT", path, "wrong hash"), 400)
	expect(t, call(h, "HEAD", path, ""), 404)
	expect(t, call(h, "PUT", path, data), 204)
	expect(t, call(h, "PUT", path, data), 204)
	expect(t, call(h, "PUT", path, "corrupt"), 400)
	if raw := expect(t, call(h, "GET", path, ""), 200); raw != data {
		t.Fatal("corrupted asset")
	}
	expect(t, call(h, "HEAD", path, ""), 200)
	expect(t, call(h, "GET", strings.Replace(path, ws, other, 1), ""), 404)
	expect(t, call(h, "POST", changes, body), 200)
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum(""), ""), 204)
}

func TestRequestLimits(t *testing.T) {
	h := serve(t, t.TempDir())
	for _, test := range []struct {
		method, path string
		size         int64
	}{
		{"PUT", prefix + "/assets/" + checksum(""), maxAsset + 1},
		{"POST", changes, maxPayload + 1},
	} {
		r := httptest.NewRequest(test.method, test.path, nil)
		r.Header.Set("Authorization", "Bearer "+testToken)
		r.ContentLength = test.size
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		expect(t, w, 413)
	}
}

func TestAssetManifestMatchesContent(t *testing.T) {
	h := serve(t, t.TempDir())
	id := checksum("a")
	expect(t, call(h, "PUT", prefix+"/assets/"+id, "a"), 204)
	withAsset := func(body string) string {
		return strings.Replace(body, `"assets":[]`,
			fmt.Sprintf(`"assets":[{"hash":%q,"size":1,"format":"image/png"}]`, id), 1)
	}
	expect(t, call(h, "POST", changes, withAsset(seed)), 400)
	data := fmt.Sprintf(`{"id":%q,"position":0,"content":[{"type":"image","asset_id":%q,"width":240,"name":"이미지","caption":"설명"}]}`, uid(20), id)
	body := op(1, document(10, 0, data))
	expect(t, call(h, "POST", changes, body), 400)
	expect(t, call(h, "POST", changes, withAsset(strings.Replace(body, "240", "0", 1))), 400)
	expect(t, call(h, "POST", changes, strings.Replace(withAsset(body), "image/png", strings.Repeat("가", 86), 1)), 400)
	expect(t, call(h, "POST", changes, strings.Replace(withAsset(body), "A000", "a000", 1)), 400)
	expect(t, call(h, "POST", changes, strings.Replace(withAsset(body), "image/png", `x\u0000`, 1)), 400)
	expect(t, call(h, "POST", changes, strings.Replace(withAsset(body), `"size":1`, `"size":134217729`, 1)), 413)
	expect(t, call(h, "POST", changes, withAsset(body)), 200)
}
