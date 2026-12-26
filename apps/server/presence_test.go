package main

import (
	"context"
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/iotest"
	"time"
)

func TestCanceledPresenceBeforeRouting(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "a", testToken)
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	for _, path := range []string{prefix + "/presence", changes, commentsPath} {
		r := httptest.NewRequestWithContext(ctx, "POST", path, nil)
		r.Header.Set("Authorization", "Bearer "+testToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if path != prefix+"/presence" {
			expect(t, w, 500)
		} else if w.Body.Len() != 0 || w.Header().Get("Content-Type") != "" {
			t.Errorf("canceled presence returned an error before routing: %d", w.Code)
		}
	}
}

func TestCanceledPresence(t *testing.T) {
	h := serve(t, t.TempDir())
	user := login(t, h, "a", testToken)
	ctx, cancel := context.WithCancel(withUser(t.Context(), user.UserID))
	cancel()
	const path = prefix + "/presence"
	for _, body := range []io.Reader{
		iotest.ErrReader(io.ErrUnexpectedEOF),
		strings.NewReader(presenceJSON(1, 10, 20, "editing")),
	} {
		r := httptest.NewRequestWithContext(ctx, "POST", path, body)
		r.Header.Set("Authorization", "Bearer "+testToken)
		w := httptest.NewRecorder()
		h.mux.ServeHTTP(w, r)
		if w.Body.Len() != 0 || w.Header().Get("Content-Type") != "" {
			t.Errorf("attempted to respond to a disconnected presence client: %d", w.Code)
		}
	}
	// A truncated body alone is not proof that the client disconnected.
	live := httptest.NewRequest("POST", path, iotest.ErrReader(io.ErrUnexpectedEOF))
	w := httptest.NewRecorder()
	h.mux.ServeHTTP(w, live)
	expect(t, w, 500)
}

func presenceJSON(client, doc, row int, activity string) string {
	return fmt.Sprintf(`{"clientID":%q,"documentID":%q,"rowID":%q,"offset":1,"endRowID":%q,"endOffset":3,
		"outline":true,"viewport":%q,"activity":%q,"pointerRowID":%q,"pointerOffset":0}`,
		uid(client), uid(doc), uid(row), uid(row), uid(row), activity, uid(row))
}

func anchoredPresence(raw string) string {
	return strings.TrimSuffix(raw, "}") + `,"anchor":{"key":"8000000008","preferNext":false},
		"endAnchor":{"key":"8000000018","preferNext":true},
		"pointerAnchor":{"key":"f000000008","preferNext":true}}`
}

func presenceResponse(t *testing.T, response *httptest.ResponseRecorder) presencePage {
	t.Helper()
	body := expect(t, response, 200)
	var page presencePage
	if err := json.Unmarshal([]byte(body), &page, json.RejectUnknownMembers(true)); err != nil ||
		!page.SupportsAnchors || page.Participants == nil || strings.Contains(body, "session") || strings.Contains(body, "expires") {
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
	editor := anchoredPresence(presenceJSON(1, 10, 20, "editing"))
	viewer := presenceJSON(2, 10, 20, "viewing")
	otherDoc := anchoredPresence(presenceJSON(1, 11, 21, "idle"))
	expect(t, requestAs(h, "", "POST", path, editor), 401)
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
	matches := func(a *presenceAnchor, key string, next bool) bool {
		return a != nil && a.Key == key && a.PreferNext != nil && *a.PreferNext == next
	}
	if !matches(person.Anchor, "8000000008", false) || !matches(person.EndAnchor, "8000000018", true) ||
		!matches(person.PointerAnchor, "f000000008", true) {
		t.Fatal("lost a relative position or its affinity across document aliases")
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
	if p := peer(); p.Seq != 2 || len(p.Participants) != 1 || p.Participants[0].Activity != "idle" ||
		p.Participants[0].Anchor == nil || p.Participants[0].Anchor.Key != person.Anchor.Key {
		t.Fatal("wrong document cursor or idle state", p)
	}
	if p := presenceResponse(t, call(h, "POST", path, editor)); p.Seq != 3 || len(p.Participants) != 1 ||
		p.Participants[0].UserID != b.UserID || p.Participants[0].Email != b.Email ||
		p.Participants[0].Anchor != nil || p.Participants[0].EndAnchor != nil || p.Participants[0].PointerAnchor != nil {
		t.Fatal(p)
	}
	expect(t, requestAs(h, otherToken, "DELETE", alias+"/"+uid(2), ""), 204)
	if len(presenceResponse(t, call(h, "POST", path, editor)).Participants) != 0 {
		t.Fatal("explicit leave was ignored")
	}
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	viewer = anchoredPresence(strings.Replace(viewer, "viewing", "editing", 1))
	if p := peer(); p.Role != "viewer" {
		t.Fatal(p)
	}
	if p := presenceResponse(t, call(h, "POST", path, editor)); len(p.Participants) != 1 ||
		p.Participants[0].Activity != "viewing" || p.Participants[0].Role != "viewer" || p.Participants[0].Anchor == nil {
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

func TestPresenceAnchorValidationAndCompatibility(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "a", otherToken)
	const path = prefix + "/presence"
	expect(t, call(h, "POST", changes, op(1, document(10, 0, rankedLine(20, "8")))), 200)
	legacy := presenceJSON(1, 10, 20, "viewing")
	otherWindow := presenceJSON(2, 10, 20, "idle")
	post := func(raw string, status int) {
		t.Helper()
		expect(t, call(h, "POST", path, raw), status)
	}
	raw := anchoredPresence(legacy)
	for _, invalid := range []string{
		strings.Replace(raw, `"key":"8000000008",`, "", 1),
		strings.Replace(raw, `"8000000008"`, "null", 1),
		strings.Replace(raw, "8000000008", "800000008", 1),
		strings.Replace(raw, "8000000008", strings.Repeat("8", 513), 1),
		strings.Replace(raw, "8000000018", "8000000017", 1),
		strings.Replace(raw, "f000000008", "F000000008", 1),
		strings.Replace(raw, "8000000018", "g000000018", 1),
		strings.Replace(raw, `,"preferNext":false`, "", 1),
		strings.Replace(raw, `"preferNext":true`, `"preferNext":null`, 1),
		strings.Replace(raw, `"preferNext":true`, `"preferNext":1`, 1),
		strings.Replace(raw, `"preferNext":true`, `"preferNext":true,"text":"private"`, 1),
		strings.Replace(raw, `"pointerRowID":"`+uid(20)+`","pointerOffset":0,`, "", 1),
		strings.Replace(raw, `"anchor":`, `"supportsAnchors":true,"anchor":`, 1),
	} {
		post(invalid, 400)
	}
	peer := func() *httptest.ResponseRecorder {
		return requestAs(h, otherToken, "POST", path, otherWindow)
	}
	if count := len(presenceResponse(t, peer()).Participants); count != 0 {
		t.Fatal("invalid anchor was published")
	}
	// Either end of a selection can land in an empty row. Other anchors
	// remain usable even before an inserted character reaches the server.
	longest := strings.Repeat("a", 511) + "8"
	one := strings.TrimSuffix(legacy, "}") + `,"endAnchor":{"key":"` + longest + `","preferNext":false}}`
	post(one, 200)
	response := peer()
	got := presenceResponse(t, response)
	if len(got.Participants) != 1 || got.Participants[0].Anchor != nil || got.Participants[0].EndAnchor == nil ||
		got.Participants[0].EndAnchor.Key != longest || got.Seq != 1 {
		t.Fatal("independent selection endpoint was lost")
	}
	var oldPage struct {
		Participants []struct {
			Offset        int  `json:"offset"`
			EndOffset     int  `json:"endOffset"`
			PointerOffset *int `json:"pointerOffset"`
		} `json:"participants"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &oldPage); err != nil || len(oldPage.Participants) != 1 {
		t.Fatal("older reader rejected an extended reply", err)
	}
	old := oldPage.Participants[0]
	if old.Offset != 1 || old.EndOffset != 3 || old.PointerOffset == nil || *old.PointerOffset != 0 {
		t.Fatal("legacy offsets changed")
	}
	post(legacy, 200)
	if raw := expect(t, peer(), 200); strings.Contains(raw, `"endAnchor"`) {
		t.Fatal("a newer legacy position retained a stale anchor")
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
	next := false
	peer.Anchor = &presenceAnchor{Key: "8000000008", PreferNext: &next}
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
	peer.Anchor = nil
	peers, err := registry.exchange(ws, otherToken, peer, start.Add(presenceLifetime-time.Nanosecond))
	if err != nil || len(peers) != maxUserWindows || peers[0].Anchor == nil {
		t.Fatal(err, len(peers))
	}
	peers, err = registry.exchange(ws, otherToken, peer, start.Add(presenceLifetime))
	if err != nil || len(peers) != 0 || len(registry.windows) != 1 {
		t.Fatal("expired windows retained", err)
	}
}

func TestPresencePageWithMaximumAnchors(t *testing.T) {
	var registry presenceRegistry
	now := time.Now()
	next := false
	anchor := &presenceAnchor{Key: strings.Repeat("f", 511) + "8", PreferNext: &next}
	row, offset := uid(20), 0
	here := participant{Email: strings.Repeat("a", 512), Role: "editor", location: location{
		DocumentID: uid(10), RowID: row, EndRowID: row, PointerRowID: &row, PointerOffset: &offset,
		Activity: "editing", Anchor: anchor, EndAnchor: anchor, PointerAnchor: anchor,
	}}
	var peers []participant
	for i := range maxParticipants {
		here.UserID, here.ClientID = uid(i+1), uid(i+1000)
		var err error
		peers, err = registry.exchange(ws, here.UserID, here, now)
		if err != nil || len(peers) != i {
			t.Fatal("unexpected participant limit", i, err)
		}
	}
	// AccountHTTP accepts at most 2 MiB for the whole response.
	body, err := json.Marshal(presencePage{Participants: peers, Role: "editor", Seq: 1, SupportsAnchors: true})
	if err != nil || len(body) > 2<<20 {
		t.Fatal("presence page exceeds the client's receive bound", len(body), err)
	}
	here.ClientID = uid(9999)
	if _, err := registry.exchange(ws, here.UserID, here, now); err != errPresenceFull || len(registry.windows) != maxParticipants {
		t.Fatal("a full document accepted another window", err)
	}
}
