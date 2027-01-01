package main

import (
	"encoding/json/v2"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPrivateBatchResume(t *testing.T) {
	h := serve(t, t.TempDir())
	owner := login(t, h, "a", testToken)
	viewer := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(viewer.Email, "viewer")), 200)
	path := tabsPath + "/" + uid(12) + "/assets"
	first, next := checksum("abc"), checksum("xy")
	body := fmt.Sprintf(`[{"hash":%q,"size":3},{"hash":%q,"size":2}]`, first, next)
	expect(t, call(h, "POST", path, body), 404)
	h.objects = newMemoryObjects()
	expect(t, call(h, "PUT", path+"/"+first, "abc"), 204)
	before := h.trafficReport().Routes[personalFile]
	result := expect(t, call(h, "POST", path, body), 200)
	if strings.TrimSpace(result) != fmt.Sprintf("[%q]", next) {
		t.Fatal(result)
	}
	after := h.trafficReport().Routes[personalFile]
	if after.Requests != before.Requests+1 || after.Received-before.Received != uint64(len(body)) || after.Sent-before.Sent != uint64(len(result)) {
		t.Fatal("incorrect probe traffic", before, after)
	}
	all := fmt.Sprintf("[%q,%q]", first, next)
	if got := expect(t, requestAs(h, otherToken, "POST", path, body), 200); strings.TrimSpace(got) != all {
		t.Fatal("another owner saw staged files")
	}
	if got := expect(t, call(h, "POST", tabsPath+"/"+uid(13)+"/assets", body), 200); strings.TrimSpace(got) != all {
		t.Fatal("another tab saw staged files")
	}
	expect(t, call(h, "PUT", path+"/"+next, "xy"), 204)
	if got := expect(t, call(h, "POST", path, body), 200); strings.TrimSpace(got) != "[]" {
		t.Fatal(got)
	}
	_, file := privateAssetPaths(filepath.Join(h.root, ws), privateScope(ws, owner.UserID, uid(12)), first)
	if err := os.WriteFile(file, []byte("bad"), 0600); err != nil {
		t.Fatal(err)
	}
	if got := expect(t, call(h, "POST", path, body), 200); strings.TrimSpace(got) != fmt.Sprintf("[%q]", first) {
		t.Fatal("corrupt file marked present", got)
	}
}

func TestPrivateBatchLimits(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	h.objects = newMemoryObjects()
	path := tabsPath + "/" + uid(12) + "/assets"
	items := make([]string, privateBatchLimit+1)
	for i := range items {
		items[i] = fmt.Sprintf(`{"hash":%q,"size":3}`, checksum(fmt.Sprint(i)))
	}
	body := "[" + strings.Join(items[:privateBatchLimit], ",") + "]"
	result := expect(t, call(h, "POST", path, body), 200)
	var missing []string
	if err := json.Unmarshal([]byte(result), &missing); err != nil || len(missing) != privateBatchLimit {
		t.Fatal("incomplete probe", len(missing), err)
	}
	expect(t, call(h, "POST", path, "["+strings.Join(items, ",")+"]"), 413)
	for _, invalid := range []string{"[]", "[null]", `[{"hash":"../","size":1}]`, "[" + items[0] + "," + items[0] + "]",
		strings.Replace(body, `"size":3`, `"size":-1`, 1),
		strings.Replace(body, `"size":3`, `"size":67108864`, 1)} {
		expect(t, call(h, "POST", path, invalid), 400)
	}
}
