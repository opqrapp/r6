package main

import (
	"context"
	"encoding/json/v2"
	"errors"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

const inviteB = `{"email":" B@EXAMPLE.invalid "}`

func invitationResult(t *testing.T, response *httptest.ResponseRecorder) catalog.Invitation {
	t.Helper()
	var item catalog.Invitation
	raw := expect(t, response, 200)
	if err := json.Unmarshal([]byte(raw), &item); err != nil || !uuid.MatchString(item.ID) {
		t.Fatal("invalid invitation", raw, err)
	}
	return item
}

func incoming(t *testing.T, h *server, token string) []catalog.Invitation {
	t.Helper()
	var list invitationList
	raw := expect(t, requestAs(h, token, "GET", receivedInvitations, ""), 200)
	if err := json.Unmarshal([]byte(raw), &list); err != nil {
		t.Fatal(err)
	}
	return list.Invitations
}

func inviteAndJoin(t *testing.T, h *server, team string) {
	t.Helper()
	invitation := invitationResult(t, call(h, "POST", organizationsPath+"/"+team+"/invitations", inviteB))
	expect(t, requestAs(h, otherToken, "POST", receivedInvitations+"/"+invitation.ID+"/accept", `{"replaceShares":true}`), 204)
}

func TestInvitationBeforeLoginAndDeliveryFailure(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID
	invites := path + "/invitations"
	calls := 0
	h.sendInvitationMail = func(_ context.Context, i catalog.Invitation) error {
		calls++
		if i.Email != "b@example.invalid" || i.InviterEmail != "a@example.invalid" || i.OrganizationName != team.Name || i.Message != "" {
			t.Fatal("unexpected mail for a legacy invitation")
		}
		return errors.New("recipient not allowed")
	}
	expect(t, call(h, "PUT", path+"/members", inviteB), 405)
	sent := invitationResult(t, call(h, "POST", invites, `{"email":"b@example.invalid"}`))
	duplicate := invitationResult(t, call(h, "POST", invites, inviteB))
	if sent.MailStatus != "failed" || sent.ID != duplicate.ID || calls != 1 {
		t.Fatal(sent, duplicate, calls)
	}
	h = serve(t, root)
	login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	got := incoming(t, h, otherToken)
	if len(got) != 1 || got[0].ID != sent.ID || got[0].OrganizationName != team.Name ||
		got[0].MailStatus != "failed" || len(incoming(t, h, thirdToken)) != 0 {
		t.Fatal("incoming invitations", got)
	}
	received := receivedInvitations + "/" + sent.ID
	expect(t, requestAs(h, otherToken, "GET", path+"/members", ""), 404)
	expect(t, requestAs(h, otherToken, "GET", invites, ""), 404)
	expect(t, requestAs(h, thirdToken, "POST", received+"/accept", `{"replaceShares":false}`), 404)
	expect(t, requestAs(h, thirdToken, "DELETE", received, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", received+"/accept", "{}"), 400)
	expect(t, requestAs(h, otherToken, "POST", received+"/accept", `{"replaceShares":false}`), 204)
	if len(incoming(t, h, otherToken)) != 0 || organizationRole(t, h, otherToken, team.ID, true, true) != "member" {
		t.Fatal("accept did not consume invitation")
	}
	expect(t, requestAs(h, otherToken, "POST", received+"/accept", `{"replaceShares":false}`), 404)
}

func TestInvitationMessage(t *testing.T) {
	h := serve(t, t.TempDir())
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID + "/invitations"
	var messages []string
	h.sendInvitationMail = func(_ context.Context, i catalog.Invitation) error {
		messages = append(messages, i.Message)
		return nil
	}
	for _, invalid := range []string{
		`"secret\u0000"`, `"a\rb"`, `"\t"`, "123", `"` + strings.Repeat("🌿", 241) + `"`,
	} {
		body := `{"email":"b@example.invalid","message":` + invalid + `}`
		if failure := expect(t, call(h, "POST", path, body), 400); strings.Contains(failure, "secret") {
			t.Fatal("message leaked in error")
		}
	}
	firstLine := strings.Repeat("🌿", 238)
	want := firstLine + "\n팀"
	body := `{"email":"b@example.invalid","message":"  ` + firstLine + `\r\n팀  "}`
	first := invitationResult(t, call(h, "POST", path, body))
	duplicate := invitationResult(t, call(h, "POST", path, inviteB))
	if first.Message != want || duplicate.ID != first.ID || duplicate.Message != want ||
		len(messages) != 1 || messages[0] != want {
		t.Fatal("creation and retry must preserve one normalized message")
	}
	login(t, h, "b", otherToken)
	second := invitationResult(t, call(h, "POST", path+"/"+first.ID+"/resend", ""))
	got := incoming(t, h, otherToken)
	if len(got) != 1 || got[0].ID != second.ID || got[0].Message != want || second.Message != want ||
		len(messages) != 2 || messages[1] != want {
		t.Fatal("inbox and resent mail must contain the same message")
	}
	expect(t, call(h, "DELETE", path+"/"+second.ID, ""), 204)
	empty := expect(t, call(h, "POST", path, `{"email":"b@example.invalid","message":" \r\n　"}`), 200)
	if strings.Contains(empty, `"message"`) || len(messages) != 3 || messages[2] != "" {
		t.Fatal("empty invitation message must be omitted")
	}
}

func TestInvitationResendDeclineAndCancel(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	team := createTeam(t, h)
	invites := organizationsPath + "/" + team.ID + "/invitations"
	first := invitationResult(t, call(h, "POST", invites, inviteB))
	if first.MailStatus != "disabled" {
		t.Fatal(first)
	}
	h.sendInvitationMail = func(context.Context, catalog.Invitation) error { return nil }
	next := invitationResult(t, call(h, "POST", invites+"/"+first.ID+"/resend", ""))
	if next.ID == first.ID || next.MailStatus != "sent" {
		t.Fatal(next)
	}
	expect(t, requestAs(h, otherToken, "POST", receivedInvitations+"/"+first.ID+"/accept", `{"replaceShares":false}`), 404)
	expect(t, requestAs(h, otherToken, "DELETE", receivedInvitations+"/"+next.ID, ""), 204)
	last := invitationResult(t, call(h, "POST", invites, inviteB))
	expect(t, call(h, "DELETE", invites+"/"+last.ID, ""), 204)
	expect(t, requestAs(h, otherToken, "POST", receivedInvitations+"/"+last.ID+"/accept", `{"replaceShares":false}`), 404)
	if len(incoming(t, h, otherToken)) != 0 || organizationRole(t, h, otherToken, team.ID, true, true) != "" {
		t.Fatal("unexpected membership or invitation")
	}
}

func TestAcceptanceDoesNotWaitForMail(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	team := createTeam(t, h)
	started, release := make(chan struct{}), make(chan struct{})
	h.sendInvitationMail = func(ctx context.Context, _ catalog.Invitation) error {
		close(started)
		select {
		case <-release:
			return nil
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	response := make(chan *httptest.ResponseRecorder, 1)
	go func() { response <- call(h, "POST", organizationsPath+"/"+team.ID+"/invitations", inviteB) }()
	select {
	case <-started:
	case <-time.After(3 * time.Second):
		t.Fatal("mail did not start")
	}
	pending := incoming(t, h, otherToken)
	if len(pending) != 1 || pending[0].MailStatus != "sending" {
		t.Fatal(pending)
	}
	accept := receivedInvitations + "/" + pending[0].ID + "/accept"
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() { result <- requestAs(h, otherToken, "POST", accept, `{"replaceShares":false}`) }()
	select {
	case reply := <-result:
		close(release)
		expect(t, reply, 204)
	case <-time.After(3 * time.Second):
		close(release)
		t.Fatal("delivery blocked membership change")
	}
	expect(t, <-response, 200)
	if len(incoming(t, h, otherToken)) != 0 {
		t.Fatal("delivery revived invitation")
	}
}

func TestInvitationMailRequiresBetaChannel(t *testing.T) {
	t.Setenv("R6_EMAIL_ACCOUNT_ID", "0123456789abcdef0123456789abcdef")
	t.Setenv("R6_EMAIL_ENDPOINT", "https://r6-beta-email.int.exe.xyz")
	root := t.TempDir()
	h := serve(t, root)
	for _, channel := range []string{"", "prod", "beta"} {
		if channel != "" {
			if err := os.WriteFile(filepath.Join(root, ".channel"), []byte(channel), 0600); err != nil {
				t.Fatal(err)
			}
		}
		h.configureInvitationMail()
		if (h.sendInvitationMail != nil) != (channel == "beta") {
			t.Fatal("unexpected sender configuration", channel)
		}
	}
}

func TestAdminInvitationSurvivesRetryAndResend(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID + "/invitations"
	const admin = `{"email":"b@example.invalid","role":"admin","message":"함께해요"}`
	first := invitationResult(t, call(h, "POST", path, admin))
	if first.Role != catalog.InviteAdmin || invitationResult(t, call(h, "POST", path, admin)) != first {
		t.Fatal("retry failed to preserve admin invitation", first)
	}
	expect(t, call(h, "POST", path, inviteB), 409)
	local, err := newHandler(root, true)
	if err != nil {
		t.Fatal(err)
	}
	if err := local.open(); err != nil {
		t.Fatal(err)
	}
	defer local.catalog.Close()
	h = local
	login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	expect(t, requestAs(h, otherToken, "GET", path, ""), 404)
	next := invitationResult(t, call(h, "POST", path+"/"+first.ID+"/resend", ""))
	if next.ID == first.ID || next.Role != catalog.InviteAdmin || next.Message != first.Message {
		t.Fatal("invalid resent invitation", next)
	}
	if got := incoming(t, h, otherToken); len(got) != 1 || got[0] != next {
		t.Fatal("recipient did not see admin role", got)
	}
	const accept = `{"replaceShares":false}`
	join := receivedInvitations + "/" + next.ID + "/accept"
	expect(t, requestAs(h, otherToken, "POST", receivedInvitations+"/"+first.ID+"/accept", accept), 404)
	expect(t, requestAs(h, thirdToken, "POST", join, accept), 404)
	expect(t, requestAs(h, otherToken, "POST", join, accept), 204)
	if got := organizationRole(t, h, otherToken, team.ID, true, true); got != "admin" {
		t.Fatal("wrong role after accepting", got)
	}
	expect(t, requestAs(h, otherToken, "POST", path, `{"email":"c@example.invalid","role":"member"}`), 200)
}

func TestInvitationRejectsUnapprovedRoles(t *testing.T) {
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	team := createTeam(t, h)
	path := organizationsPath + "/" + team.ID + "/invitations"
	for _, role := range []string{`"Admin"`, `"admin "`, `""`, `true`, `null`, `1`} {
		expect(t, call(h, "POST", path, `{"email":"b@example.invalid","role":`+role+`}`), 400)
	}
	i := invitationResult(t, call(h, "POST", path, inviteB))
	if i.Role != catalog.InviteMember {
		t.Fatal("legacy invitation must default to member", i)
	}
	expect(t, call(h, "POST", path, `{"email":"b@example.invalid","role":"admin"}`), 409)
	expect(t, call(h, "POST", path+"/"+i.ID+"/resend", `{"role":"admin"}`), 400)
	join := receivedInvitations + "/" + i.ID + "/accept"
	expect(t, requestAs(h, otherToken, "POST", join, `{"replaceShares":false,"role":"admin"}`), 400)
	expect(t, requestAs(h, otherToken, "POST", join, `{"replaceShares":false}`), 204)
	expect(t, requestAs(h, otherToken, "POST", path, `{"email":"c@example.invalid","role":"admin"}`), 403)
}
