package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

func managementList(t *testing.T, h *server, query string) []catalog.Workspace {
	t.Helper()
	raw := expect(t, call(h, "GET", spaces+query, ""), 200)
	var page workspacePage
	if err := json.Unmarshal([]byte(raw), &page); err != nil {
		t.Fatal(err)
	}
	return page.Workspaces
}

func TestWorkspaceMetadataLifecycle(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	a := login(t, h, "a", testToken)
	login(t, h, "b", otherToken)
	primary := defaultResult(t, call(h, "POST", defaultPath, ""))
	if !primary.IsDefault || !primary.CanManage {
		t.Fatalf("default: %+v", primary)
	}
	const remove = `{"revision":0,"deleted":true}`
	expect(t, call(h, "PATCH", spaces+"/"+primary.ID, remove), 409)
	expect(t, call(h, "PATCH", prefix, remove), 404)
	expect(t, call(h, "POST", changes, seed), 200)
	const rename = `{"revision":0,"name":" 새 이름 "}`
	expect(t, requestAs(h, otherToken, "PATCH", prefix, rename), 404)
	renamed := defaultResult(t, call(h, "PATCH", prefix, rename))
	if renamed.Name != "새 이름" || renamed.ID != ws || renamed.Revision != 1 || renamed.IsDefault || !renamed.CanManage {
		t.Fatalf("rename: %+v", renamed)
	}
	registration := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"자료"}`, a.PersonalOrganizationID, ws)
	h = serve(t, dir)
	for _, request := range []struct{ method, path, body string }{
		{"PATCH", prefix, rename}, {"GET", prefix, ""}, {"POST", spaces, registration},
	} {
		if current := defaultResult(t, call(h, request.method, request.path, request.body)); current != renamed {
			t.Fatalf("restart/retry changed identity: %+v", current)
		}
	}
	expect(t, call(h, "PATCH", prefix, remove), 409)
	expect(t, call(h, "PATCH", prefix, `{"name":"다른 이름","revision":0}`), 409)
	asset := prefix + "/assets/" + checksum("raw")
	expect(t, call(h, "PUT", asset, "raw"), 204)
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() { result <- call(h, "GET", changes+"?after=1&wait=20", "") }()
	waitForSubscriber(t, h, filepath.Join(h.root, ws))
	const trash = `{"revision":1,"deleted":true}`
	for range 2 {
		deleted := defaultResult(t, call(h, "PATCH", prefix, trash))
		if !deleted.Deleted || deleted.Revision != 2 {
			t.Fatalf("trash: %+v", deleted)
		}
	}
	select {
	case response := <-result:
		expect(t, response, 404)
	case <-time.After(3 * time.Second):
		t.Fatal("poll did not stop on deletion")
	}
	for _, request := range []struct{ method, path, body string }{
		{"GET", prefix, ""}, {"GET", changes, ""}, {"HEAD", changes, ""}, {"POST", changes, seed},
		{"GET", asset, ""}, {"PUT", asset, "raw"}, {"POST", spaces, registration}, {"PATCH", prefix, rename},
	} {
		expect(t, call(h, request.method, request.path, request.body), 404)
	}
	if list := managementList(t, h, ""); len(list) != 2 || list[0].ID != primary.ID || list[1].Name != "회사 작업공간" {
		t.Fatalf("active: %+v", list)
	}
	if list := managementList(t, h, "?trash=1"); len(list) != 1 || list[0].ID != ws || !list[0].Deleted {
		t.Fatalf("trash: %+v", list)
	}
	if raw := expect(t, requestAs(h, otherToken, "GET", spaces+"?trash=1", ""), 200); strings.Contains(raw, ws) {
		t.Fatal(raw)
	}
	const restore = `{"revision":2,"deleted":false}`
	expect(t, requestAs(h, otherToken, "PATCH", prefix, restore), 404)
	for range 2 {
		restored := defaultResult(t, call(h, "PATCH", prefix, restore))
		if restored.Deleted || restored.Name != renamed.Name || restored.Revision != 3 {
			t.Fatalf("restore: %+v", restored)
		}
	}
	expect(t, call(h, "PATCH", prefix, trash), 409)
	if len(managementList(t, h, "?trash=1")) != 0 || len(events(t, h, 0).Events) != 1 {
		t.Fatal("restore lost events")
	}
	if raw := expect(t, call(h, "GET", asset, ""), 200); raw != "raw" {
		t.Fatal(raw)
	}
}

func TestWorkspaceManagementProtectsFirstPublishedAndLocal(t *testing.T) {
	dir := t.TempDir()
	h := serve(t, dir)
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	sqlExec(t, fixtureDB(t, h), "INSERT INTO memberships VALUES(?,?,'admin')", b.UserID, a.PersonalOrganizationID)
	local, err := newHandler(dir, true)
	if err != nil {
		t.Fatal(err)
	}
	local.catalog = h.catalog
	const remove = `{"revision":0,"deleted":true}`
	if list := managementList(t, local, ""); len(list) != 2 || !list[0].IsDefault || list[0].Published || !list[1].CanManage {
		t.Fatalf("local: %+v", list)
	}
	expect(t, call(local, "PATCH", prefix, remove), 409)
	target := spaces + "/" + other
	expect(t, requestAs(local, otherToken, "PATCH", target, remove), 404)
	expect(t, call(local, "PATCH", target, remove), 200)
	if list := managementList(t, local, "?trash=1"); len(list) != 1 || list[0].ID != other {
		t.Fatalf("local trash: %+v", list)
	}
	expect(t, call(local, "PATCH", target, `{"revision":1,"deleted":false}`), 200)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, requestAs(h, otherToken, "PATCH", prefix, remove), 409)
	if active := defaultResult(t, call(h, "POST", defaultPath, "")); active.ID != ws || !active.IsDefault {
		t.Fatal(active)
	}
}

func TestWorkspacePatchValidation(t *testing.T) {
	h := serve(t, t.TempDir())
	for _, body := range []string{
		`{}`, `{"revision":0}`, `{"name":"abc"}`, `{"name":"abc","deleted":true,"revision":0}`,
		`{"revision":-1,"deleted":false}`, `{"name":"  ","revision":0}`, `{"name":"a/b","revision":0}`,
		`{"revision":0,"name":"a\u0000b"}`, `{"revision":0,"deleted":1}`, `{"revision":0,"other":false}`,
	} {
		expect(t, call(h, "PATCH", prefix, body), 400)
	}
	for _, q := range []string{"?trash=", "?trash=1&trash=1", "?trash=2"} {
		expect(t, call(h, "GET", spaces+q, ""), 400)
	}
}

func TestConcurrentWorkspaceRenames(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	responses := make(chan *httptest.ResponseRecorder, 2)
	for _, name := range []string{"Mac A", "Mac B"} {
		go func() {
			responses <- call(h, "PATCH", prefix, fmt.Sprintf(`{"name":%q,"revision":0}`, name))
		}()
	}
	first, second := <-responses, <-responses
	if first.Code == 409 {
		first, second = second, first
	}
	winner := defaultResult(t, first)
	expect(t, second, 409)
	if current := defaultResult(t, call(h, "GET", prefix, "")); current != winner || current.Revision != 1 {
		t.Fatalf("unexpected rename result: %+v", current)
	}
}
