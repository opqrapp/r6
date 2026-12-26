package main

import (
	"encoding/json/v2"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/auth"
	"r6/server/internal/catalog"
)

const (
	teamsPath   = "/v1/teams"
	previewPath = teamsPath + "/preview"
	joinPath    = teamsPath + "/join"
)

func createTeam(t *testing.T, h *server, n int) catalog.Team {
	t.Helper()
	payload := fmt.Sprintf(`{"name":" 공동 작업 ","requestID":%q}`, uid(n))
	raw := expect(t, call(h, "POST", teamsPath, payload), 200)
	var team catalog.Team
	if json.Unmarshal([]byte(raw), &team) != nil || !uuid.MatchString(team.ID) || team.Name != "공동 작업" {
		t.Fatal(raw)
	}
	return team
}

func inviteBody(t *testing.T, h *server, team string) string {
	t.Helper()
	before := time.Now().UTC().Truncate(time.Second)
	raw := expect(t, call(h, "POST", teamsPath+"/"+team+"/invites", "{}"), 200)
	var result auth.InviteCode
	if json.Unmarshal([]byte(raw), &result) != nil || len(result.Code) != 43 ||
		result.ExpiresAt.Nanosecond() != 0 || result.ExpiresAt.Before(before.Add(10*time.Minute)) ||
		result.ExpiresAt.After(time.Now().Add(10*time.Minute)) {
		t.Fatal("bad invitation")
	}
	return fmt.Sprintf(`{"code":%q}`, result.Code)
}

func TestTeamDiscussionBetweenIndependentAccounts(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", changes, seed), 200)
	team := createTeam(t, h, 901)
	if team.ID == a.PersonalOrganizationID || team.ID == b.PersonalOrganizationID {
		t.Fatal("team reused a personal organization")
	}
	h = serve(t, root)
	if createTeam(t, h, 901) != team {
		t.Fatal("retry created another team")
	}
	expect(t, call(h, "POST", teamsPath, fmt.Sprintf(`{"name":"다름","requestID":%q}`, uid(901))), 409)
	expect(t, call(h, "POST", teamsPath+"/"+a.PersonalOrganizationID+"/invites", "{}"), 404)
	expect(t, requestAs(h, otherToken, "POST", teamsPath+"/"+team.ID+"/invites", "{}"), 404)
	body := inviteBody(t, h, team.ID)
	for range 2 {
		raw := expect(t, requestAs(h, otherToken, "POST", previewPath, body), 200)
		var preview catalog.InvitePreview
		if json.Unmarshal([]byte(raw), &preview) != nil || preview.Team != team || preview.InviterEmail != a.Email {
			t.Fatal(raw)
		}
	}
	// A preview and an existing member's mistaken attempt cannot grant or consume access.
	expect(t, requestAs(h, otherToken, "GET", spaces+"?organization="+team.ID, ""), 404)
	expect(t, call(h, "POST", joinPath, body), 409)
	raw := expect(t, requestAs(h, otherToken, "POST", joinPath, body), 200)
	var joined catalog.Team
	if json.Unmarshal([]byte(raw), &joined) != nil || joined != team {
		t.Fatal(raw)
	}
	expect(t, requestAs(h, thirdToken, "POST", joinPath, body), 404)
	expect(t, requestAs(h, thirdToken, "POST", previewPath, body), 404)
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	profile := login(t, h, "b", otherToken)
	if profile.PersonalOrganizationID != b.PersonalOrganizationID || len(profile.Organizations) != 2 {
		t.Fatal(profile)
	}

	input := fmt.Sprintf(`{"organizationID":%q,"name":"팀 노트","requestID":%q}`, team.ID, uid(902))
	space := defaultResult(t, call(h, "POST", spaces, input))
	if space.OrganizationID != team.ID {
		t.Fatal(space)
	}
	path := spaces + "/" + space.ID
	expect(t, requestAs(h, otherToken, "GET", path+"/members", ""), 404)
	doc := document(10, 0, line(20, 0, "👩‍💻문장")+","+line(21, 1, "예시입니다."))
	expect(t, call(h, "POST", path+"/changes", strings.Replace(op(1, doc), ws, space.ID, 1)), 200)
	expect(t, call(h, "POST", path+"/comments", question(b.UserID)), 200)
	fetched := expect(t, requestAs(h, otherToken, "GET", path+"/comments", ""), 200)
	if !strings.Contains(fetched, b.UserID) || !strings.Contains(fetched, a.Email) {
		t.Fatal(fetched)
	}
	expect(t, requestAs(h, otherToken, "POST", path+"/comments", response(31, `"body":"확인했어요"`)), 200)
	expect(t, requestAs(h, thirdToken, "GET", path+"/comments", ""), 404)
	h = serve(t, root)
	reply := expect(t, call(h, "GET", path+"/comments?after=1", ""), 200)
	if !strings.Contains(reply, b.Email) || !strings.Contains(reply, "확인했어요") {
		t.Fatal(reply)
	}
}

func TestTeamInviteExpiryRevocationAndRestart(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	a := login(t, h, "a", testToken)
	login(t, h, "b", otherToken)
	team := createTeam(t, h, 901)
	expired, err := h.invites.Issue(team.ID, a.UserID, time.Now().Add(-11*time.Minute))
	if err != nil {
		t.Fatal(err)
	}
	expect(t, requestAs(h, otherToken, "POST", joinPath, fmt.Sprintf(`{"code":%q}`, expired.Code)), 404)
	prior := inviteBody(t, h, team.ID)
	h = serve(t, root)
	expect(t, requestAs(h, otherToken, "POST", joinPath, prior), 404)
	body := inviteBody(t, h, team.ID)
	expect(t, requestAs(h, otherToken, "POST", previewPath, body), 200)
	sqlExec(t, fixtureDB(t, h), "DELETE FROM memberships WHERE user_id=? AND organization_id=?", a.UserID, team.ID)
	expect(t, requestAs(h, otherToken, "POST", previewPath, body), 404)
	expect(t, requestAs(h, otherToken, "POST", joinPath, body), 404)
	expect(t, call(h, "POST", teamsPath, fmt.Sprintf(`{"name":"공동 작업","requestID":%q}`, uid(901))), 404)
}

func TestTeamCreationAndSingleUseUnderContention(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	results := make(chan *httptest.ResponseRecorder, 2)
	for range 2 {
		go func() {
			request := fmt.Sprintf(`{"name":"공동 작업","requestID":%q}`, uid(901))
			results <- call(h, "POST", teamsPath, request)
		}()
	}
	if expect(t, <-results, 200) != expect(t, <-results, 200) {
		t.Fatal("team creation race")
	}
	team := createTeam(t, h, 901)
	body := inviteBody(t, h, team.ID)
	for _, token := range []string{otherToken, thirdToken} {
		go func() { results <- requestAs(h, token, "POST", joinPath, body) }()
	}
	a, b := <-results, <-results
	if a.Code == 404 {
		a, b = b, a
	}
	expect(t, a, 200)
	expect(t, b, 404)
	var count int
	if err := fixtureDB(t, h).QueryRow("SELECT count(*) FROM memberships WHERE organization_id=?", team.ID).Scan(&count); err != nil || count != 2 {
		t.Fatal("invitation admitted more than one account")
	}
}

func TestTeamRequestBoundaries(t *testing.T) {
	h := serve(t, t.TempDir())
	team := createTeam(t, h, 901)
	for _, raw := range []string{
		`{}`, `{"name":"공동","requestID":"bad"}`,
		fmt.Sprintf(`{"name":" ","requestID":%q}`, uid(902)),
		fmt.Sprintf(`{"name":"a/b","requestID":%q}`, uid(902)),
		fmt.Sprintf(`{"name":%q,"requestID":%q}`, strings.Repeat("가", 86), uid(902)),
	} {
		expect(t, call(h, "POST", teamsPath, raw), 400)
	}
	for _, path := range []string{joinPath, previewPath} {
		expect(t, call(h, "POST", path, `{"code":"short"}`), 400)
		expect(t, call(h, "POST", path+"?code=leaked", "{}"), 400)
		expect(t, call(h, "POST", path, fmt.Sprintf(`{"code":%q}`, auth.Secret())), 404)
	}
	for range 16 {
		inviteBody(t, h, team.ID)
	}
	expect(t, call(h, "POST", teamsPath+"/"+team.ID+"/invites", "{}"), 429)
	local, err := newHandler(t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	local.catalog = h.catalog
	for _, path := range []string{teamsPath, joinPath, previewPath, teamsPath + "/" + team.ID + "/invites", commentsPath} {
		expect(t, call(local, "POST", path, "{}"), 404)
	}
	expect(t, call(local, "GET", membersPath, ""), 404)
}

func TestOnlyCreatorCanRevokeTeamAccess(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h, 901)
	members := teamsPath + "/" + team.ID + "/members"
	expect(t, requestAs(h, otherToken, "POST", joinPath, inviteBody(t, h, team.ID)), 200)
	raw := expect(t, call(h, "GET", members, ""), 200)
	if !strings.Contains(raw, a.Email) || !strings.Contains(raw, b.Email) {
		t.Fatal(raw)
	}
	checkOwner := func(token string, want bool) {
		t.Helper()
		raw := expect(t, requestAs(h, token, "GET", "/v1/me", ""), 200)
		var profile catalog.Profile
		if err := json.Unmarshal([]byte(raw), &profile); err != nil {
			t.Fatal(err)
		}
		for _, org := range profile.Organizations {
			if org.CanManageMembers != (want && org.ID == team.ID) || org.Role != "admin" {
				t.Fatalf("incorrect management rights: %+v", org)
			}
		}
	}
	checkOwner(testToken, true)
	checkOwner(otherToken, false)
	expect(t, requestAs(h, otherToken, "GET", members, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", teamsPath+"/"+team.ID+"/invites", "{}"), 404)
	expect(t, requestAs(h, otherToken, "DELETE", members+"/"+a.UserID, ""), 404)
	expect(t, call(h, "DELETE", members+"/"+a.UserID, ""), 409)
	pending := inviteBody(t, h, team.ID)
	input := fmt.Sprintf(`{"organizationID":%q,"name":"공동","requestID":%q}`, team.ID, uid(902))
	space := defaultResult(t, call(h, "POST", spaces, input))
	path := spaces + "/" + space.ID
	expect(t, call(h, "POST", path+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 200)
	done := make(chan *httptest.ResponseRecorder, 2)
	for _, suffix := range []string{"/changes?after=1", "/comments?after=0"} {
		go func() { done <- requestAs(h, otherToken, "GET", path+suffix+"&wait=20", "") }()
	}
	waitForSubscriber(t, h, filepath.Join(h.root, space.ID))
	waitForSubscriber(t, h, filepath.Join(h.root, space.ID, "comments"))
	expect(t, call(h, "DELETE", members+"/"+b.UserID, ""), 204)
	for range 2 {
		select {
		case got := <-done:
			expect(t, got, 404)
		case <-time.After(3 * time.Second):
			t.Fatal("access revocation left a subscription open")
		}
	}
	expect(t, requestAs(h, otherToken, "POST", joinPath, pending), 404)
	expect(t, requestAs(h, otherToken, "GET", path+"/members", ""), 404)
	expect(t, requestAs(h, otherToken, "POST", path+"/changes", seed), 404)
	expect(t, requestAs(h, otherToken, "POST", path+"/comments", question(a.UserID)), 404)
	if raw := expect(t, call(h, "GET", members, ""), 200); strings.Contains(raw, b.Email) {
		t.Fatal("removed member still visible")
	}
	// Retrying a lost DELETE response must not invalidate a newly issued invitation.
	fresh := inviteBody(t, h, team.ID)
	expect(t, call(h, "DELETE", members+"/"+b.UserID, ""), 204)
	expect(t, requestAs(h, otherToken, "POST", joinPath, fresh), 200)
}

func TestPersonalAndLegacyAdminsCannotManageMembers(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	db := fixtureDB(t, h)
	legacy := uid(900)
	sqlExec(t, db, "INSERT INTO organizations VALUES(?, '기존 조직', NULL)", legacy)
	sqlExec(t, db, "INSERT INTO memberships VALUES(?,?,'admin')", a.UserID, legacy)
	for _, id := range []string{legacy, a.PersonalOrganizationID} {
		path := teamsPath + "/" + id
		expect(t, call(h, "POST", path+"/invites", "{}"), 404)
		expect(t, call(h, "GET", path+"/members", ""), 404)
		expect(t, call(h, "DELETE", path+"/members/"+b.UserID, ""), 404)
		// The catalog must check eligibility again even for a server-issued code.
		code, err := h.invites.Issue(id, a.UserID, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		body := fmt.Sprintf(`{"code":%q}`, code.Code)
		expect(t, requestAs(h, otherToken, "POST", previewPath, body), 404)
		expect(t, requestAs(h, otherToken, "POST", joinPath, body), 404)
	}
	if raw := expect(t, call(h, "GET", "/v1/me", ""), 200); strings.Contains(raw, `"canManageMembers":true`) {
		t.Fatal(raw)
	}
}
