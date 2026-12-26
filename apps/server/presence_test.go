package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func presenceJSON(client, doc, row int, activity string) string {
	return fmt.Sprintf(`{"clientID":%q,"documentID":%q,"rowID":%q,"offset":1,"endRowID":%q,"endOffset":3,
		"outline":true,"viewport":%q,"activity":%q,"pointerRowID":%q,"pointerOffset":0}`,
		uid(client), uid(doc), uid(row), uid(row), uid(row), activity, uid(row))
}

func presenceResponse(t *testing.T, response *httptest.ResponseRecorder) presencePage {
	t.Helper()
	body := expect(t, response, 200)
	var page presencePage
	if err := json.Unmarshal([]byte(body), &page, json.RejectUnknownMembers(true)); err != nil ||
		page.Participants == nil || strings.Contains(body, "session") || strings.Contains(body, "expires") {
		t.Fatalf("bad response %s %v", body, err)
	}
	return page
}

func TestPresenceAuthorizedAcrossProjections(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	b := login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")), document(11, 0, rankedLine(21, "8")))), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	guest := guestWorkspace(t, h, otherToken)
	const path = prefix + "/presence"
	alias := spaces + "/" + guest.ID + "/presence"
	editor := presenceJSON(1, 10, 20, "editing")
	viewer := presenceJSON(2, 10, 20, "viewing")
	otherDoc := presenceJSON(1, 11, 21, "idle")
	expect(t, requestAs(h, otherToken, "POST", path, viewer), 404)
	expect(t, requestAs(h, otherToken, "POST", alias, otherDoc), 404)
	expect(t, requestAs(h, thirdToken, "POST", alias, viewer), 404)
	if page := presenceResponse(t, call(h, "POST", path, editor)); len(page.Participants) != 0 || page.Role != "owner" {
		t.Fatal(page)
	}
	peer := func() presencePage {
		t.Helper()
		return presenceResponse(t, requestAs(h, otherToken, "POST", alias, viewer))
	}
	got := peer()
	if len(got.Participants) != 1 || got.Role != "editor" || got.Seq != 1 {
		t.Fatal(got)
	}
	person := got.Participants[0]
	if person.Email != "a@example.invalid" || person.Role != "owner" || person.ClientID != uid(1) ||
		person.Activity != "editing" || person.Offset != 1 || person.EndOffset != 3 || !person.Outline ||
		person.Viewport == nil || *person.Viewport != uid(20) || person.PointerOffset == nil || *person.PointerOffset != 0 {
		t.Fatalf("incorrect authenticated cursor %+v", person)
	}
	// Reusing a public client ID cannot impersonate or evict a different session.
	expect(t, requestAs(h, otherToken, "POST", alias, editor), 409)
	expect(t, requestAs(h, otherToken, "DELETE", alias+"/"+uid(1), ""), 204)
	if len(peer().Participants) != 1 {
		t.Fatal("guest evicted another user's window")
	}
	if p := presenceResponse(t, call(h, "POST", path, otherDoc)); len(p.Participants) != 0 ||
		len(peer().Participants) != 0 {
		t.Fatal("cursor leaked between documents")
	}
	expect(t, call(h, "POST", path, strings.Replace(editor, "editing", "idle", 1)), 200)
	expect(t, call(h, "POST", changes, op(2, folder(3))), 200)
	expect(t, call(h, "POST", changes, op(3, document(10, 1, rankedLine(20, "8")))), 200)
	if p := peer(); p.Seq != 2 || len(p.Participants) != 1 || p.Participants[0].Activity != "idle" {
		t.Fatal("wrong document cursor or idle state", p)
	}
	if p := presenceResponse(t, call(h, "POST", path, editor)); p.Seq != 3 || len(p.Participants) != 1 ||
		p.Participants[0].UserID != b.UserID || p.Participants[0].Email != b.Email {
		t.Fatal(p)
	}
	expect(t, requestAs(h, otherToken, "DELETE", alias+"/"+uid(2), ""), 204)
	if len(presenceResponse(t, call(h, "POST", path, editor)).Participants) != 0 {
		t.Fatal("explicit leave was ignored")
	}
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	viewer = strings.Replace(viewer, "viewing", "editing", 1)
	if p := peer(); p.Role != "viewer" {
		t.Fatal(p)
	}
	if p := presenceResponse(t, call(h, "POST", path, editor)); len(p.Participants) != 1 ||
		p.Participants[0].Activity != "viewing" || p.Participants[0].Role != "viewer" {
		t.Fatal("read-only visitor claimed to edit")
	}
	h = serve(t, root)
	if p := peer(); len(p.Participants) != 0 {
		t.Fatal("presence was persisted")
	}
	expect(t, call(h, "POST", path, editor), 200)
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	expect(t, requestAs(h, otherToken, "POST", alias, viewer), 404)
	if p := presenceResponse(t, call(h, "POST", path, editor)); len(p.Participants) != 0 {
		t.Fatal("revoked guest stayed visible")
	}
	if len(events(t, h, 0).Events) != 3 {
		t.Fatal("presence advanced the durable event log")
	}
}

func TestPresenceValidationAndSessionCleanup(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "a", otherToken) // Another device of the same account.
	const path = prefix + "/presence"
	location := presenceJSON(1, 10, 20, "viewing")
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	for _, raw := range []string{
		"{}", strings.Replace(location, "viewing", "message", 1),
		strings.Replace(location, `"offset":1`, `"offset":-1`, 1),
		strings.Replace(location, `"pointerOffset":0`, `"pointerOffset":null`, 1),
		strings.Replace(location, `"endOffset":3`, `"endOffset":67108865`, 1),
		strings.Replace(location, uid(1), strings.ToLower(uid(1)), 1),
		strings.Replace(location, "{", `{"email":"forged",`, 1),
		strings.Replace(location, "{", `{"role":"owner",`, 1),
		strings.Replace(location, "{", `{"text":"not allowed",`, 1),
	} {
		expect(t, call(h, "POST", path, raw), 400)
	}
	expect(t, call(h, "POST", path, location), 200)
	second := presenceJSON(2, 10, 20, "idle")
	get := func() presencePage {
		return presenceResponse(t, requestAs(h, otherToken, "POST", path, second))
	}
	if len(get().Participants) != 1 {
		t.Fatal("another window of this account was hidden")
	}
	expect(t, call(h, "DELETE", "/v1/session", ""), 204)
	if len(get().Participants) != 0 {
		t.Fatal("logged out session stayed present")
	}
}

func TestPresenceExpiryAndBounds(t *testing.T) {
	var registry presenceRegistry
	start := time.Now()
	peer := participant{UserID: uid(1), location: location{ClientID: uid(1), DocumentID: uid(10)}}
	for i := range maxUserWindows {
		peer.ClientID = uid(i + 1)
		if _, err := registry.exchange(ws, testToken, peer, start); err != nil {
			t.Fatal(err)
		}
	}
	peer.ClientID = uid(100)
	if _, err := registry.exchange(ws, testToken, peer, start); err != errPresenceFull {
		t.Fatal("window cap missing")
	}
	peer.UserID = uid(2)
	peers, err := registry.exchange(ws, otherToken, peer, start.Add(presenceLifetime-time.Nanosecond))
	if err != nil || len(peers) != maxUserWindows {
		t.Fatal(err, len(peers))
	}
	peers, err = registry.exchange(ws, otherToken, peer, start.Add(presenceLifetime))
	if err != nil || len(peers) != 0 || len(registry.windows) != 1 {
		t.Fatal("expired windows retained", err)
	}
}
