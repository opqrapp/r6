package main

import (
	"encoding/base64"
	"encoding/json/v2"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func readerRequest(h *server, method, path, password string, cookie *http.Cookie) *httptest.ResponseRecorder {
	var body string
	if method == "POST" {
		body = url.Values{"password": {password}}.Encode()
	}
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	if method == "POST" {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	if cookie != nil {
		req.AddCookie(cookie)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w
}

func readerManage(t *testing.T, h *server, path, body string) publicationState {
	t.Helper()
	method := "PUT"
	if body == "" {
		method = "GET"
		path += "?preview=1"
	}
	result := expect(t, call(h, method, path, body), 200)
	var state publicationState
	if err := json.Unmarshal([]byte(result), &state); err != nil {
		t.Fatal(err)
	}
	return state
}

func postForReaders(t *testing.T, h *server, path, password string) publicationState {
	t.Helper()
	preview := readerManage(t, h, path, "")
	if preview.Current == nil {
		t.Fatal("expected a preview")
	}
	body := fmt.Sprintf(`{"action":"create","source":%q,"version":"","duration":3600,"password":%q}`, preview.Current.Source, password)
	state := readerManage(t, h, path, body)
	if !strings.HasPrefix(state.Path, "/p/") || state.Version == "" {
		t.Fatal("missing publication address or version")
	}
	return state
}

func firstReaderDownload(t *testing.T, page string) string {
	t.Helper()
	match := regexp.MustCompile(`href="(/p/[^"]+/assets/[^"]+)"`).FindStringSubmatch(page)
	if match == nil {
		t.Fatalf("missing download in %.800s", page[max(0, len(page)-800):])
	}
	return match[1]
}

func TestPublicReaderPasswordAndRetirement(t *testing.T) {
	h := serve(t, t.TempDir())
	const file = "초대장 원본"
	const password = "행사 12.24 +&?"
	const path = prefix + "/publications/"
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum(file), file), 204)
	first := op(1, document(10, 0, imageLine(20, file, 11)), document(11, 0, line(21, 0, "내부 문서")))
	expect(t, call(h, "POST", changes, withFiles(first, file)), 200)
	state := postForReaders(t, h, path+uid(10), password)
	read := func(cookie *http.Cookie) string {
		t.Helper()
		w := readerRequest(h, "GET", state.Path, "", cookie)
		for key, value := range map[string]string{
			"Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
			"Content-Security-Policy": "frame-ancestors 'none'", "X-Robots-Tag": "noindex",
		} {
			if !strings.Contains(w.Header().Get(key), value) {
				t.Fatalf("missing %s", key)
			}
		}
		return expect(t, w, 200)
	}
	private := func(raw string) {
		t.Helper()
		if !strings.Contains(raw, "<title>스페이서</title>") || !strings.Contains(raw, "게시 암호") ||
			strings.Contains(raw, "문서 10") || strings.Contains(raw, "/assets/") {
			t.Fatalf("invalid password page: %.500s", raw)
		}
	}
	private(read(nil))
	private(expect(t, readerRequest(h, "POST", state.Path, "다른 암호", nil), 403))
	signedIn := readerRequest(h, "POST", state.Path, password, nil)
	expect(t, signedIn, 303)
	cookies := signedIn.Result().Cookies()
	if signedIn.Header().Get("Location") != state.Path || len(cookies) != 1 {
		t.Fatal("expected one cookie and a redirect to the original URL")
	}
	cookie := cookies[0]
	if !cookie.Secure || !cookie.HttpOnly || cookie.SameSite != http.SameSiteLaxMode || cookie.Path != state.Path {
		t.Fatal("cookie must be limited to this publication")
	}
	page := read(cookie)
	if !strings.Contains(page, "문서 10") || !strings.Contains(page, "만료") ||
		strings.Contains(page, "내부 문서") || strings.Contains(page, uid(11)) || strings.Contains(page, checksum(file)) {
		t.Fatal("wrong publication or linked target exposed")
	}
	asset := firstReaderDownload(t, page)
	for _, method := range []string{"GET", "HEAD"} {
		expect(t, readerRequest(h, method, asset, "", nil), 404)
		expect(t, readerRequest(h, method, asset, "", cookie), 200)
	}
	w := readerRequest(h, "GET", asset, "", cookie)
	if expect(t, w, 200) != file || !strings.HasPrefix(w.Header().Get("Content-Disposition"), "attachment") {
		t.Fatal("expected original download")
	}
	expect(t, readerRequest(h, "GET", asset+"?preview=1", "", cookie), 404)
	changed := readerManage(t, h, path+uid(10), fmt.Sprintf(`{"action":"settings","version":%q,"password":"new"}`, state.Version))
	private(read(cookie))
	expect(t, readerRequest(h, "GET", asset, "", cookie), 404)
	expect(t, readerRequest(h, "POST", state.Path, password, nil), 403)
	expect(t, readerRequest(h, "POST", state.Path, "new", nil), 303)
	readerManage(t, h, path+uid(10), fmt.Sprintf(`{"action":"stop","version":%q}`, changed.Version))
	expect(t, readerRequest(h, "GET", state.Path, "", cookie), 404)
	expect(t, readerRequest(h, "GET", asset, "", cookie), 404)
}

func TestPublicReaderFrozenContentAndExpiration(t *testing.T) {
	h := serve(t, t.TempDir())
	path := prefix + "/publications/" + uid(10)
	const old = "기존 원본"
	const updated = "변경된 원본"
	replace := func(i int, content string) {
		t.Helper()
		expect(t, call(h, "PUT", prefix+"/assets/"+checksum(content), content), 204)
		raw := op(i, document(10, i-1, imageLine(20, content, 0)))
		expect(t, call(h, "POST", changes, withFiles(raw, content)), 200)
	}
	replace(1, old)
	state := postForReaders(t, h, path, "")
	get := func(address string, status int) string {
		t.Helper()
		return expect(t, readerRequest(h, "GET", address, "", nil), status)
	}
	oldURL := firstReaderDownload(t, get(state.Path, 200))
	replace(2, updated)
	if get(oldURL, 200) != old || firstReaderDownload(t, get(state.Path, 200)) != oldURL {
		t.Fatal("workspace change mutated the publication")
	}
	preview := readerManage(t, h, path, "")
	readerManage(t, h, path, fmt.Sprintf(`{"action":"update","source":%q,"version":%q}`, preview.Current.Source, state.Version))
	newURL := firstReaderDownload(t, get(state.Path, 200))
	if newURL == oldURL || get(newURL, 200) != updated {
		t.Fatal("attachment version did not change")
	}
	get(oldURL, 404)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.Exec("UPDATE web_publications SET expires_at=1"); err != nil {
		t.Fatal(err)
	}
	get(newURL, 404)
	get(state.Path, 404)
}

func TestPublicReaderPrivateAttachment(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	png := "\x89PNG\r\n\x1a\n"
	archive := fmt.Sprintf(`{"name":"<안내문>","isSaved":true,"rows":[{"id":%q,"depth":0,"content":[
		{"type":"style","style":1},{"type":"text","text":"<오늘>","marks":1,"href":"https://example.org/"},
		{"type":"image","asset_id":%q,"name":"안내.png","caption":"안내 그림"}]}],"files":[
		{"id":%q,"asset":{"hash":%q,"size":%d},"bytes":%q}],"comments":["팀 대화"]}`,
		uid(20), uid(30), uid(30), checksum(png), len(png), base64.StdEncoding.EncodeToString([]byte(png)))
	tab := tabsPath + "/" + uid(12)
	expect(t, call(h, "POST", tab, tabChange(70, 0, "write", archive)), 200)
	state := postForReaders(t, h, prefix+"/private-publications/"+uid(12), "")
	page := expect(t, readerRequest(h, "GET", state.Path, "", nil), 200)
	for _, value := range []string{"&lt;안내문&gt;", "<strong>&lt;오늘&gt;</strong>", `href="https://example.org/"`, "안내 그림", `aria-level="1"`} {
		if !strings.Contains(page, value) {
			t.Errorf("missing %s", value)
		}
	}
	if strings.Contains(page, "<오늘>") || strings.Contains(page, "팀 대화") || strings.Contains(page, "ZgotmplZ") {
		t.Error("unexpected private page content")
	}
	address := firstReaderDownload(t, page)
	w := readerRequest(h, "GET", address+"?preview=1", "", nil)
	if expect(t, w, 200) != png || w.Header().Get("Content-Type") != "image/png" {
		t.Fatal("missing inline image")
	}
	w = readerRequest(h, "GET", address, "", nil)
	if expect(t, w, 200) != png || w.Header().Get("Content-Type") != "application/octet-stream" {
		t.Fatal("expected original file as download")
	}
	expect(t, call(h, "POST", tab, tabChange(70, 1, "close", "")), 200)
	expect(t, readerRequest(h, "GET", address, "", nil), 404)
}

func TestPublicReaderWorktreeAndLimits(t *testing.T) {
	h := serve(t, t.TempDir())
	doc := op(1, document(10, 0, line(20, 0, "열린 문서")))
	expect(t, call(h, "POST", changes, doc), 200)
	path := prefix + "/publications/" + uid(10)
	state := postForReaders(t, h, path, "암호")
	h.worktreeKey = testToken
	expect(t, call(h, "GET", path, ""), 401)
	expect(t, readerRequest(h, "GET", state.Path, "", nil), 200)
	expect(t, readerRequest(h, "GET", "/p/invalid", "", nil), 404)
	w := readerRequest(h, "POST", state.Path, "암호", nil)
	expect(t, w, 303)
	cookie := w.Result().Cookies()[0]
	if cookie.Secure {
		t.Fatal("local development reader uses a private loopback HTTP address")
	}
	for range cap(h.slots) {
		h.slots <- struct{}{}
	}
	html := expect(t, readerRequest(h, "GET", state.Path, "", cookie), 200)
	if !strings.Contains(html, "열린 문서") {
		t.Fatal("public reading should be independent from authenticated writes")
	}
	for range 9 {
		expect(t, readerRequest(h, "POST", state.Path, "", nil), 403)
	}
	expect(t, readerRequest(h, "POST", state.Path, "", nil), 429)
}

func TestPublicReaderRowNumbers(t *testing.T) {
	numbered := int64(8)
	number := publicationContent{{Type: "style", Style: &numbered}}
	doc := publicationSnapshot{Rows: []publicationRow{
		{Content: number}, {Depth: 1, Content: number}, {Content: number},
		{Depth: 1, Content: number}, {Depth: 1, Content: number}, {}, {Content: number},
	}}
	rows := publicationView("token", publicPage{Snapshot: doc}).Rows
	for i, want := range []string{"1.", "1.", "2.", "1.", "2.", "", "1."} {
		if rows[i].Marker != want {
			t.Errorf("row %d got %q, want %q", i, rows[i].Marker, want)
		}
	}
}
