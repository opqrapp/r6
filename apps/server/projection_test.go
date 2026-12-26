package main

import (
	"database/sql"
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

func projectedPage(t *testing.T, h *server, token, alias string, after int) page {
	t.Helper()
	raw := expect(t, requestAs(h, token, "GET", fmt.Sprintf("%s/%s/changes?after=%d", spaces, alias, after), ""), 200)
	var result page
	if err := json.Unmarshal([]byte(raw), &result); err != nil || result.Events == nil || !result.SupportsCRDT {
		t.Fatalf("bad projected page %v %s", err, raw)
	}
	for index, e := range result.Events {
		parsed, err := parse([]byte(e.Payload), alias)
		if err != nil || e.Seq != int64(index+after+1) || e.Digest != checksum(e.Payload) || *parsed.Seed != (e.Seq == 1) ||
			len(parsed.Changes) != 1 || parsed.Changes[0].ID != uid(10) || parsed.Changes[0].Parent != nil {
			t.Fatalf("invalid projected event %+v %v", e, err)
		}
	}
	return result
}

func underFolder(document string) string {
	return strings.Replace(document, `"kind"`, fmt.Sprintf(`"parent":%q,"kind"`, uid(101)), 1)
}

func forAlias(body, alias string) string {
	return strings.Replace(body, ws, alias, 1)
}

func TestProjectionPreservesCompactRows(t *testing.T) {
	guest := catalog.Workspace{SourceID: ws, ID: uid(100), DocumentID: uid(10)}
	full := []byte(op(2, document(10, 1, rankedLine(20, "7")+","+rankedLine(21, "9"))))
	raw, err := project(full, guest)
	if err != nil || len(raw) > len(full) {
		t.Fatal("projected rows exceed the submitted size", err, string(raw))
	}
	if _, err := parse(raw, guest.ID); err != nil {
		t.Fatal(err)
	}
}

func TestSingleDocumentRoundTrip(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	old := strings.Replace(rankedLine(20, "8"), "본문", "변경 전 비밀", 1)
	first := op(1, folder(1), underFolder(document(10, 0, old)), document(11, 0, rankedLine(21, "8")))
	expect(t, call(h, "POST", changes, first), 200)
	crdt := `"crdt":[{"prefix":"8","start":0,"count":2}]`
	currentRow := strings.Replace(rankedLine(20, "8"), `"rank"`, crdt+`,"rank"`, 1)
	currentDoc := underFolder(document(10, 1, currentRow))
	expect(t, call(h, "POST", changes, op(2, currentDoc)), 200)
	path := documentCollaborators(10)
	expect(t, call(h, "PUT", documentCollaborators(101), shareRequest(b.Email, "editor")), 404)
	for range 2 {
		list := sharingRoster(t, call(h, "PUT", path, shareRequest(b.Email, "editor")))
		if len(list) != 2 || !list[0].Inherited || list[1].Inherited || list[1].UserID != b.UserID {
			t.Fatalf("incorrect document roster: %+v", list)
		}
	}
	guest := guestWorkspace(t, h, otherToken)
	if guest.ID == ws || !uuid.MatchString(guest.ID) || guest.DocumentID != uid(10) || guest.Name != "문서 10" ||
		guest.CanManage || guest.IsDefault || guest.CanMigrateLocalV2 || guest.Role != "editor" || !guest.Published {
		t.Fatalf("invalid projection: %+v", guest)
	}
	alias := spaces + "/" + guest.ID
	for _, blocked := range []string{prefix, changes, collaboratorsPath, path, alias + "/documents/" + uid(11) + "/collaborators"} {
		expect(t, requestAs(h, otherToken, "GET", blocked, ""), 404)
	}
	expect(t, requestAs(h, thirdToken, "GET", alias, ""), 404)
	expect(t, call(h, "GET", alias, ""), 404)
	if len(sharingRoster(t, requestAs(h, otherToken, "GET", alias+"/collaborators", ""))) != 2 {
		t.Fatal("missing single-document roster")
	}
	tree := expect(t, requestAs(h, otherToken, "GET", alias+"/entries", ""), 200)
	if strings.Contains(tree, uid(101)) || strings.Contains(tree, uid(11)) || !strings.Contains(tree, uid(10)) {
		t.Fatal(tree)
	}
	checkSeed := func(h *server) {
		t.Helper()
		page := projectedPage(t, h, otherToken, guest.ID, 0)
		if len(page.Events) != 1 {
			t.Fatal("guest received history before joining")
		}
		body := page.Events[0].Payload
		if !strings.Contains(body, crdt) || strings.Contains(body, "비밀") || strings.Contains(body, ws) ||
			strings.Contains(body, uid(101)) || !strings.Contains(body, uid(2)) {
			t.Fatal(body)
		}
	}
	checkSeed(h)
	h = serve(t, root)
	checkSeed(h)
	private := document(11, 1, strings.Replace(rankedLine(21, "8"), "본문", "비밀", 1))
	expect(t, call(h, "POST", changes, op(3, private, underFolder(document(10, 2, rankedLine(20, "8"))))), 200)
	got := projectedPage(t, h, otherToken, guest.ID, 1)
	if len(got.Events) != 1 || strings.Contains(got.Events[0].Payload, "비밀") {
		t.Fatal("mixed event leaked another document")
	}
	post := func(raw string, status int) string {
		t.Helper()
		return expect(t, requestAs(h, otherToken, "POST", alias+"/changes", forAlias(raw, guest.ID)), status)
	}
	post(op(4, folder(4)), 403)
	post(op(4, document(11, 3, rankedLine(21, "8"))), 403)
	post(op(4, document(10, 3, rankedLine(20, "8")), private), 403)
	post(op(4, underFolder(document(10, 3, rankedLine(20, "8")))), 403)
	post(op(4, strings.Replace(document(10, 3, rankedLine(20, "8")), "문서 10", "게스트 변경", 1)), 403)
	post(op(4, document(10, 2, rankedLine(20, "8"))), 409)
	edit := " \n" + op(4, document(10, 3, strings.Replace(rankedLine(20, "8"), "본문", "같이", 1))) + "  "
	for range 2 {
		if got := post(edit, 200); got != `{"seq":3}` {
			t.Fatal(got)
		}
	}
	post(strings.TrimSpace(edit), 409)
	if e := projectedPage(t, h, otherToken, guest.ID, 2).Events; len(e) != 1 || e[0].Payload != forAlias(edit, guest.ID) {
		t.Fatal("guest did not receive exact outbox bytes")
	}
	saved := events(t, h, 3).Events
	if len(saved) != 1 || !strings.Contains(saved[0].Payload, "같이") || !strings.Contains(saved[0].Payload, uid(101)) ||
		!strings.Contains(saved[0].Payload, ws) || strings.Contains(saved[0].Payload, guest.ID) {
		t.Fatal("source document parent or identity lost")
	}
	expect(t, call(h, "POST", changes, op(5, document(10, 4, rankedLine(20, "8")))), 200)
	post(edit, 200) // Its source parent changed since the first receipt.
	expect(t, call(h, "PUT", path, shareRequest(c.Email, "viewer")), 200)
	second := guestWorkspace(t, h, thirdToken)
	page := projectedPage(t, h, thirdToken, second.ID, 0)
	if second.ID == guest.ID || len(page.Events) != 1 || strings.Contains(page.Events[0].Payload, "같이") {
		t.Fatal("second invite reused the first guest's history")
	}
	expect(t, call(h, "PUT", path, shareRequest(b.Email, "viewer")), 200)
	post(edit, 403)
	if guestWorkspace(t, h, otherToken).ID != guest.ID {
		t.Fatal("a role update replaced the guest's cursor")
	}
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(b.Email, "editor")), 200)
	if guestWorkspace(t, h, otherToken).ID != ws {
		t.Fatal("workspace grant did not supersede document grant")
	}
	expect(t, requestAs(h, otherToken, "GET", alias, ""), 404)
	expect(t, call(h, "DELETE", collaboratorsPath+"/"+b.UserID, ""), 200)
	if raw := expect(t, requestAs(h, otherToken, "GET", spaces, ""), 200); raw != `{"workspaces":[]}` {
		t.Fatal("workspace removal restored old grant")
	}
	expect(t, call(h, "PUT", path, shareRequest(b.Email, "editor")), 200)
	if guestWorkspace(t, h, otherToken).ID == guest.ID {
		t.Fatal("re-invitation reused revoked history")
	}
}

func TestDocumentWatchAndRevocation(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	guest := guestWorkspace(t, h, otherToken)
	path := spaces + "/" + guest.ID + "/changes"
	wait := func(seq int) chan *httptest.ResponseRecorder {
		result := make(chan *httptest.ResponseRecorder, 1)
		go func() { result <- requestAs(h, otherToken, "GET", fmt.Sprintf("%s?after=%d&wait=20", path, seq), "") }()
		waitForSubscriber(t, h, documentWatch(filepath.Join(h.root, ws), uid(10)))
		return result
	}
	result := wait(1)
	expect(t, call(h, "POST", changes, op(2, folder(2))), 200)
	expect(t, call(h, "POST", changes, op(3, document(10, 1, rankedLine(20, "8")))), 200)
	select {
	case response := <-result:
		if raw := expect(t, response, 200); !strings.Contains(raw, `"seq":2`) || strings.Contains(raw, uid(102)) {
			t.Fatal(raw)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("document update failed to wake guest")
	}
	result = wait(2)
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	select {
	case response := <-result:
		expect(t, response, 404)
	case <-time.After(3 * time.Second):
		t.Fatal("document revocation failed to wake guest")
	}
}

func TestConcurrentEditsToExistingRankedWorkspace(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	dir := filepath.Join(h.root, ws)
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite", filepath.Join(dir, "workspace.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	// The previous server persisted ranks without any collaboration columns.
	initial := " " + op(1, document(10, 0, rankedLine(20, "8"))) + "\n"
	sqlExec(t, db, schema)
	sqlExec(t, db, "INSERT INTO events VALUES(1,?,?,?)", uid(1), checksum(initial), initial)
	sqlExec(t, db, "INSERT INTO entries VALUES(?,'document',NULL,'문서 10',NULL,?,1)", uid(10), uid(1))
	sqlExec(t, db, "INSERT INTO rows VALUES(?,?,NULL,'8',?)", uid(20), uid(10), `[{"type":"text","text":"본문"}]`)
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "viewer")), 200)
	editor := guestWorkspace(t, h, otherToken)
	reader := guestWorkspace(t, h, thirdToken)

	// Three viewers observe a single order. The two writers race with the
	// same base and the loser posts a new, client-merged operation.
	authors := []struct{ id, token, text string }{{ws, testToken, "가본문"}, {editor.ID, otherToken, "본문나"}}
	post := func(i, number, base int, text string) *httptest.ResponseRecorder {
		author := authors[i]
		row := strings.Replace(rankedLine(20, "8"), "본문", text, 1)
		body := forAlias(op(number, document(10, base, row)), author.id)
		return requestAs(h, author.token, "POST", spaces+"/"+author.id+"/changes", body)
	}
	start := make(chan struct{})
	results := [2]chan *httptest.ResponseRecorder{}
	for i, author := range authors {
		results[i] = make(chan *httptest.ResponseRecorder, 1)
		go func() {
			<-start
			results[i] <- post(i, 2+i, 1, author.text)
		}()
	}
	close(start)
	responses := []*httptest.ResponseRecorder{<-results[0], <-results[1]}
	winner := 0
	if responses[0].Code == 409 {
		winner = 1
	}
	expect(t, responses[winner], 200)
	expect(t, responses[1-winner], 409)
	expect(t, post(1-winner, 4, winner+2, "가본문나"), 200)
	h = serve(t, root)
	expect(t, post(winner, winner+2, 1, authors[winner].text), 200)
	owner := events(t, h, 0)
	if owner.Events[0].Payload != initial || owner.Events[0].Digest != checksum(initial) {
		t.Fatal("migration replaced an existing event")
	}
	for _, stream := range []page{owner, projectedPage(t, h, otherToken, editor.ID, 0),
		projectedPage(t, h, thirdToken, reader.ID, 0)} {
		if len(stream.Events) != 3 || !strings.Contains(stream.Events[1].Payload, authors[winner].text) ||
			!strings.Contains(stream.Events[2].Payload, "가본문나") {
			t.Fatal("streams diverged after a client merge or duplicate delivery")
		}
	}
}
