package main

import (
	"encoding/base64"
	"encoding/json/v2"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"r6/server/internal/privatetabs"
)

const tabsPath = prefix + "/private-tabs"

func tabChange(client int, base int, action string, data string) string {
	body := fmt.Sprintf(`{"clientID":%q,"base":%d,"action":%q`, uid(client), base, action)
	if data != "" {
		body += fmt.Sprintf(`,"data":%q`, base64.StdEncoding.EncodeToString([]byte(data)))
	}
	return body + "}"
}

func tabList(t *testing.T, h *server, token string, client int, ids ...string) []privatetabs.Header {
	t.Helper()
	body, err := json.Marshal(privatetabs.Views{ClientID: uid(client), Open: ids})
	if err != nil {
		t.Fatal(err)
	}
	raw := expect(t, requestAs(h, token, "POST", tabsPath, string(body)), 200)
	var out privatetabs.Index
	if err = json.Unmarshal([]byte(raw), &out, json.RejectUnknownMembers(true)); err != nil || out.Tabs == nil {
		t.Fatalf("bad index %s, %v", raw, err)
	}
	for _, header := range out.Tabs {
		if header.Revision <= 0 || header.SealedByMe && !header.Sealed {
			t.Fatal(out)
		}
	}
	return out.Tabs
}

func TestPrivateTabIsolation(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	path := tabsPath + "/" + uid(12)
	input := tabChange(70, 0, "write", "비공개 원본\x00\xff")
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "공개 내용")))), 200)
	expect(t, requestAs(h, "", "POST", path, input), 401)
	expect(t, requestAs(h, otherToken, "POST", path, input), 404)
	expect(t, call(h, "GET", path, ""), 404)
	if n := len(tabList(t, h, testToken, 70)); n != 0 {
		t.Fatal(n)
	}
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "viewer")), 200)
	expect(t, call(h, "POST", path, input), 200)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	if n := len(tabList(t, h, otherToken, 70)); n != 0 {
		t.Fatal(n)
	}
	// Same ID, client and workspace for a different account.
	expect(t, requestAs(h, otherToken, "POST", path, tabChange(70, 0, "write", "B")), 200)
	expect(t, requestAs(h, otherToken, "POST", path, tabChange(70, 1, "seal", "")), 403)
	expect(t, requestAs(h, otherToken, "POST", path, tabChange(70, 1, "close", "")), 200)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 410)
	got := expect(t, call(h, "GET", path, ""), 200)
	var value privatetabs.Snapshot
	if err := json.Unmarshal([]byte(got), &value); err != nil || value.ID != uid(12) || value.Revision != 1 || string(value.Data) != "비공개 원본\x00\xff" {
		t.Fatalf("private data %s, %v", got, err)
	}
	if got := tabList(t, h, testToken, 70, uid(12)); len(got) != 1 || got[0].OtherOpen {
		t.Fatal(got)
	}
	page := searchResult(t, h, otherToken, searchPath, uid(12), "비공개")
	if len(page.Rows) != 1 || len(page.Entries) != 1 || page.Seq != 1 || len(events(t, h, 0).Events) != 1 {
		t.Fatal(page)
	}
	entries := expect(t, requestAs(h, otherToken, "GET", prefix+"/entries", ""), 200)
	if strings.Contains(entries, uid(12)) {
		t.Fatal(entries)
	}
	expect(t, call(h, "POST", strings.Replace(changes, ws, other, 1), strings.Replace(seed, ws, other, 1)), 200)
	expect(t, call(h, "GET", strings.Replace(path, ws, other, 1), ""), 404)
	expect(t, call(h, "DELETE", collaboratorsPath+"/"+b.UserID, ""), 200)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	alias := guestWorkspace(t, h, otherToken).ID
	aliasPath := strings.Replace(path, ws, alias, 1)
	expect(t, requestAs(h, otherToken, "GET", aliasPath, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", aliasPath, input), 200)
	expect(t, requestAs(h, otherToken, "POST", aliasPath, tabChange(70, 1, "seal", "")), 403)
	expect(t, call(h, "GET", aliasPath, ""), 404)
}

func TestPrivateTabVersionAndLeases(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	expect(t, call(h, "POST", changes, seed), 200)
	path := tabsPath + "/" + uid(40)
	post := func(client, base int, action, data string, status int) {
		t.Helper()
		raw := expect(t, call(h, "POST", path, tabChange(client, base, action, data)), status)
		if status == 200 {
			if action == "write" {
				base++
			}
			if raw != fmt.Sprintf(`{"id":%q,"revision":%d}`, uid(40), base) {
				t.Fatal(raw)
			}
		}
	}
	post(1, 0, "write", "가", 200)
	h = serve(t, dir)
	post(1, 0, "write", "가", 200)
	post(1, 0, "write", "나", 409)
	if got := tabList(t, h, testToken, 2, uid(40)); len(got) != 1 || !got[0].OtherOpen {
		t.Fatal(got)
	}
	post(1, 1, "close", "", 423)
	post(2, 1, "write", "다", 200)
	post(1, 1, "close", "", 409)
	post(1, 1, "seal", "", 409)
	post(1, 2, "finish", "", 409)
	post(1, 2, "seal", "", 200)
	post(1, 2, "seal", "", 200)
	if got := tabList(t, h, testToken, 1, uid(40)); len(got) != 1 || !got[0].SealedByMe || !got[0].OtherOpen {
		t.Fatal(got)
	}
	if got := tabList(t, h, testToken, 2); len(got) != 1 || !got[0].Sealed || got[0].SealedByMe {
		t.Fatal(got)
	}
	post(2, 2, "seal", "", 423)
	post(2, 2, "release", "", 423)
	post(2, 2, "close", "", 423)
	post(2, 2, "finish", "", 423)
	post(1, 2, "write", "라", 423)
	post(1, 2, "release", "", 200)
	post(1, 2, "release", "", 200)
	post(1, 2, "write", "마", 200)
	post(1, 3, "seal", "", 200)
	post(1, 3, "finish", "", 200)
	h = serve(t, dir)
	post(1, 3, "finish", "", 200)
	post(1, 3, "close", "", 410)
	post(1, 3, "write", "바", 410)
	post(1, 0, "write", "가", 410)
	if got := tabList(t, h, testToken, 1); len(got) != 0 {
		t.Fatal(got)
	}
	expect(t, call(h, "GET", path, ""), 410)
	// A delayed write cannot revive even a tab closed before its first upload.
	next := tabsPath + "/" + uid(41)
	for range 2 {
		expect(t, call(h, "POST", next, tabChange(1, 0, "close", "")), 200)
	}
	expect(t, call(h, "POST", next, tabChange(1, 0, "write", "가")), 410)
}

func TestPrivateTabConcurrentCloseAndSave(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	path := tabsPath + "/" + uid(12)
	expect(t, call(h, "POST", path, tabChange(1, 0, "write", "내용")), 200)
	var wg sync.WaitGroup
	results := make(chan int, 2)
	for _, action := range []string{"close", "seal"} {
		wg.Go(func() { results <- call(h, "POST", path, tabChange(1, 1, action, "")).Code })
	}
	wg.Wait()
	a, b := <-results, <-results
	if a != 200 {
		a, b = b, a
	}
	if a != 200 || (b != 410 && b != 423) {
		t.Fatalf("expected one winner, got %d/%d", a, b)
	}
}

func TestPrivateTabQuotaAndExpiry(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	expect(t, call(h, "POST", changes, seed), 200)
	path := tabsPath + "/" + uid(45)
	check := func() {
		t.Helper()
		total, err := h.countBytes(t.Context(), a.PersonalOrganizationID)
		if err != nil || total != h.quota.usage[a.PersonalOrganizationID].used {
			t.Fatalf("quota %d, %v", total, err)
		}
	}
	expect(t, call(h, "POST", path, tabChange(1, 0, "write", "긴 본문")), 200)
	check()
	expect(t, call(h, "POST", path, tabChange(1, 1, "write", "수정")), 200)
	check()
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	scope := privatetabs.Scope{Workspace: ws, Author: a.UserID}
	next, err := scope.List(t.Context(), db, privatetabs.Views{ClientID: uid(2)}, time.Now().Add(time.Minute))
	if err != nil || len(next.Tabs) != 1 || next.Tabs[0].OtherOpen {
		t.Fatal(next, err)
	}
	tabList(t, h, testToken, 1, uid(45))
	force := func(base int) string {
		return strings.TrimSuffix(tabChange(2, base, "close", ""), "}") + `,"force":true}`
	}
	expect(t, call(h, "POST", path, force(1)), 409)
	expect(t, call(h, "POST", path, tabChange(2, 2, "close", "")), 423)
	expect(t, call(h, "POST", path, force(2)), 200)
	check()
}

func TestPrivateTabValidation(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	path := tabsPath + "/" + uid(40)
	create := tabChange(1, 0, "write", "a")
	for _, body := range []string{
		tabChange(1, -1, "close", ""), tabChange(1, 0, "close", "x"), tabChange(1, 0, "write", ""),
		tabChange(1, 0, "bad", ""), strings.Replace(create, `"base":0`, `"base":null`, 1),
		strings.Replace(create, `"base":0`, `"author":"a"`, 1), strings.Replace(create, uid(1), "not-a-client", 1),
		strings.Replace(create, "YQ==", "*", 1),
	} {
		expect(t, call(h, "POST", path, body), 400)
	}
	expect(t, call(h, "POST", path+"?x", create), 400)
	expect(t, call(h, "GET", tabsPath+"/bad", ""), 400)
	expect(t, call(h, "POST", tabsPath, fmt.Sprintf(`{"clientID":%q,"open":["bad"]}`, uid(1))), 400)
	req := httptest.NewRequest(http.MethodPost, path, nil)
	req.Header.Set("Authorization", "Bearer "+testToken)
	req.ContentLength = 97 << 20
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	expect(t, w, 413)
	if got := tabList(t, h, testToken, 1); len(got) != 0 {
		t.Fatal(got)
	}
}

func TestPrivateTabFullQuotaAllowsRetryAndClose(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	expect(t, call(h, "POST", changes, seed), 200)
	path := tabsPath + "/" + uid(98)
	first := tabChange(1, 0, "write", "old")
	expect(t, call(h, "POST", path, first), 200)
	usage := h.quota.usage[a.PersonalOrganizationID]
	usage.used = maxOrganizationBytes
	expect(t, call(h, "POST", path, first), 200)
	usage.used = maxOrganizationBytes - 1
	expect(t, call(h, "POST", path, tabChange(1, 1, "write", "large")), 507)
	// Replacing three bytes with four requires only the last free byte.
	grow := tabChange(1, 1, "write", "four")
	expect(t, call(h, "POST", path, grow), 200)
	expect(t, call(h, "POST", path, grow), 200)
	if usage.used != maxOrganizationBytes || usage.pending != 0 || h.quota.reserved != 0 {
		t.Fatal(usage)
	}
	expect(t, call(h, "POST", path, tabChange(1, 2, "write", "longer")), 507)
	expect(t, call(h, "POST", path, tabChange(1, 2, "write", "ok")), 200)
	expect(t, call(h, "POST", path, tabChange(1, 3, "close", "")), 200)
	if usage.used != maxOrganizationBytes-4 || usage.pending != 0 {
		t.Fatal(usage)
	}
}

func TestPrivateTabLimit(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	ids := make([]string, 0, privatetabs.MaxTabs)
	for i := range privatetabs.MaxTabs {
		id := uid(i)
		ids = append(ids, id)
		expect(t, call(h, "POST", tabsPath+"/"+id, tabChange(1, 0, "write", "a")), 200)
	}
	if got := tabList(t, h, testToken, 1, ids...); len(got) != privatetabs.MaxTabs {
		t.Fatal(len(got))
	}
	path := tabsPath + "/" + uid(privatetabs.MaxTabs)
	expect(t, call(h, "POST", path, tabChange(1, 0, "write", "a")), 507)
	expect(t, call(h, "POST", tabsPath+"/"+ids[0], tabChange(1, 1, "close", "")), 200)
	expect(t, call(h, "POST", path, tabChange(1, 0, "write", "a")), 200)
}

func TestPrivateTabWriteReceiptSurvivesPeerSeal(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	path, locked := tabsPath+"/"+uid(40), tabsPath+"/"+uid(41)
	write := tabChange(1, 0, "write", "original")
	peer := tabChange(2, 0, "write", "original")
	expect(t, call(h, "POST", path, write), 200)
	expect(t, call(h, "POST", locked, write), 200)
	expect(t, call(h, "POST", locked, tabChange(2, 1, "seal", "")), 200)

	// Upgrade one open and one sealed tab from the original schema.
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sqlExec(t, db, "ALTER TABLE private_tabs DROP COLUMN writer")
	expect(t, call(h, "POST", path, write), 200)
	expect(t, call(h, "POST", locked, tabChange(1, 1, "release", "")), 423)
	expect(t, call(h, "POST", locked, tabChange(2, 1, "release", "")), 200)
	expect(t, call(h, "POST", locked, peer), 409)

	expect(t, call(h, "POST", path, tabChange(2, 1, "seal", "")), 200)
	expect(t, call(h, "POST", path, write), 200)
	expect(t, call(h, "POST", path, peer), 409)
	expect(t, call(h, "POST", path, tabChange(2, 1, "release", "")), 200)
	expect(t, call(h, "POST", path, write), 200)
	expect(t, call(h, "POST", path, peer), 409)
	next := tabChange(2, 1, "write", "next")
	expect(t, call(h, "POST", path, next), 200)
	expect(t, call(h, "POST", path, next), 200)
	expect(t, call(h, "POST", path, tabChange(1, 1, "write", "next")), 409)
}

func TestPrivateTabLeaseKeepsFullThirtySeconds(t *testing.T) {
	h := serve(t, t.TempDir())
	author := login(t, h, "a", testToken)
	expect(t, call(h, "POST", changes, seed), 200)
	id := uid(42)
	path := tabsPath + "/" + id
	expect(t, call(h, "POST", path, tabChange(1, 0, "write", "draft")), 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	scope := privatetabs.Scope{Workspace: ws, Author: author.UserID}
	check := func(at time.Time, client int, otherOpen bool, ids ...string) {
		t.Helper()
		index, err := scope.List(t.Context(), db, privatetabs.Views{ClientID: uid(client), Open: ids}, at)
		if err != nil || len(index.Tabs) != 1 || index.Tabs[0].OtherOpen != otherOpen {
			t.Fatalf("lease at %v: %+v, %v", at, index, err)
		}
	}
	start := time.Now().Add(time.Minute).Truncate(time.Second)
	renewed := start.Add(875 * time.Millisecond)
	check(start, 1, false, id)
	check(renewed, 1, false, id)
	check(renewed.Add(30*time.Second-time.Nanosecond), 2, true)
	check(renewed.Add(30*time.Second), 2, false)

	// Both close and list can be the first request after an upgrade.
	legacy := renewed.Add(time.Minute)
	check(legacy, 1, false, id)
	sqlExec(t, db, "ALTER TABLE private_tab_views DROP COLUMN expires_nanos")
	expect(t, call(h, "POST", path, tabChange(2, 1, "close", "")), 423)
	check(legacy.Add(30*time.Second), 2, true)
	check(legacy.Add(31*time.Second), 2, false)
}
