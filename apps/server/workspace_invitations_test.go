package main

import (
	"context"
	"encoding/json/v2"
	"errors"
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

const workspaceInvitesPath = prefix + "/invitations"

func workspaceInviteBody(revision string) string {
	return fmt.Sprintf(`{"email":" B@EXAMPLE.invalid ","role":"viewer","message":"같이 봐요","revision":%q}`, revision)
}

func workspaceInbox(t *testing.T, h *server, token string) []catalog.Invitation {
	t.Helper()
	var list invitationList
	raw := expect(t, requestAs(h, token, "GET", receivedInvitations, ""), 200)
	if err := json.Unmarshal([]byte(raw), &list); err != nil || list.WorkspaceInvitations == nil || len(list.Invitations) != 0 {
		t.Fatal("invalid inbox", err, raw)
	}
	return list.WorkspaceInvitations
}

func TestWorkspaceInvitationRequiresExplicitAcceptanceAfterLogin(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	expect(t, call(h, "GET", workspaceInvitesPath, ""), 404)
	expect(t, call(h, "POST", workspaceInvitesPath, workspaceInviteBody(strings.Repeat("0", 64))), 404)
	expect(t, call(h, "POST", changes, seed), 200)
	access := prefix + "/access"
	state := accessResponse(t, call(h, "GET", access, ""))
	preview := accessBody(state.Revision, shareRequest("b@example.invalid", "viewer"))
	if raw := expect(t, call(h, "POST", access, preview), 404); raw != `{"error":"recipient-not-registered"}` {
		t.Fatal(raw)
	}
	body := workspaceInviteBody(state.Revision)
	for _, bad := range []string{inviteB, strings.Replace(body, "viewer", "admin", 1), strings.Replace(body, "B@EXAMPLE.invalid", "a@b,foo@bar", 1)} {
		expect(t, call(h, "POST", workspaceInvitesPath, bad), 400)
	}
	expect(t, call(h, "POST", workspaceInvitesPath, workspaceInviteBody(strings.Repeat("0", 64))), 409)
	calls := 0
	h.sendInvitationMail = func(_ context.Context, i catalog.Invitation) error {
		calls++
		if i.WorkspaceID != ws || i.WorkspaceName != "자료" || i.Email != "B@EXAMPLE.invalid" || i.Message != "같이 봐요" || i.Role != catalog.InviteViewer {
			t.Fatal(i)
		}
		return errors.New("delivery error")
	}
	sent := invitationResult(t, call(h, "POST", workspaceInvitesPath, body))
	retry := invitationResult(t, call(h, "POST", workspaceInvitesPath, body))
	if sent.MailStatus != "failed" || retry != sent || calls != 1 {
		t.Fatal("unexpected delivery", calls, sent, retry)
	}
	h = serve(t, root)
	login(t, h, "b", otherToken)
	login(t, h, "c", thirdToken)
	got := workspaceInbox(t, h, otherToken)
	if len(got) != 1 || got[0] != sent || len(workspaceInbox(t, h, thirdToken)) != 0 {
		t.Fatal("unexpected inbox", got)
	}
	if after := accessResponse(t, call(h, "GET", access, "")); after.Revision != state.Revision || len(after.Access) != 0 {
		t.Fatal("login granted access", after)
	}
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	expect(t, requestAs(h, otherToken, "GET", workspaceInvitesPath, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", workspaceInvitesPath, body), 404)
	received := receivedWorkspaceInvitations + "/" + sent.ID
	accept := received + "/accept"
	expect(t, requestAs(h, "", "POST", accept, ""), 401)
	expect(t, requestAs(h, thirdToken, "POST", accept, ""), 404)
	expect(t, requestAs(h, thirdToken, "DELETE", received, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", accept, `{"role":"editor"}`), 400)
	expect(t, requestAs(h, otherToken, "POST", accept, ""), 204)
	expect(t, requestAs(h, otherToken, "POST", accept, ""), 404)
	guest := guestWorkspace(t, h, otherToken)
	if guest.ID != ws || guest.CanManage || guest.Role != "viewer" || len(workspaceInbox(t, h, otherToken)) != 0 {
		t.Fatal("unexpected accepted access", guest)
	}
	expect(t, requestAs(h, otherToken, "GET", workspaceInvitesPath, ""), 404)
	expect(t, requestAs(h, otherToken, "POST", workspaceInvitesPath, body), 404)
}

func TestWorkspaceInvitationResendCancelDecline(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	revision := accessResponse(t, call(h, "GET", prefix+"/access", "")).Revision
	body := strings.Replace(workspaceInviteBody(revision), "viewer", "editor", 1)
	first := invitationResult(t, call(h, "POST", workspaceInvitesPath, body))
	if first.MailStatus != "disabled" {
		t.Fatal(first)
	}
	expect(t, call(h, "DELETE", workspaceInvitesPath+"/"+first.ID, ""), 204)
	second := invitationResult(t, call(h, "POST", workspaceInvitesPath, body))
	login(t, h, "b", otherToken)
	h.sendInvitationMail = func(context.Context, catalog.Invitation) error { return nil }
	resend := workspaceInvitesPath + "/" + second.ID + "/resend"
	expect(t, requestAs(h, otherToken, "POST", resend, ""), 404)
	expect(t, call(h, "POST", resend, body), 400)
	next := invitationResult(t, call(h, "POST", resend, ""))
	if next.ID == second.ID || next.MailStatus != "sent" || next.Role != catalog.InviteEditor || next.Message != second.Message {
		t.Fatal(next)
	}
	raw := expect(t, call(h, "GET", workspaceInvitesPath, ""), 200)
	var list invitationList
	if err := json.Unmarshal([]byte(raw), &list); err != nil || len(list.Invitations) != 1 || list.Invitations[0] != next {
		t.Fatal(raw, err)
	}
	for _, old := range []string{first.ID, second.ID} {
		expect(t, requestAs(h, otherToken, "POST", receivedWorkspaceInvitations+"/"+old+"/accept", ""), 404)
	}
	expect(t, requestAs(h, otherToken, "DELETE", receivedWorkspaceInvitations+"/"+next.ID, ""), 204)
	expect(t, requestAs(h, otherToken, "POST", receivedWorkspaceInvitations+"/"+next.ID+"/accept", ""), 404)
	expect(t, requestAs(h, otherToken, "GET", prefix, ""), 404)
	expect(t, call(h, "POST", workspaceInvitesPath, body), 409)
}

func TestWorkspaceMailFailureIsDevelopmentManagerOnly(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	revision := accessResponse(t, call(h, "GET", prefix+"/access", "")).Revision
	h.developmentLinks = &developmentLinks{}
	h.sendInvitationMail = func(context.Context, catalog.Invitation) error { return errors.New("secret") }
	sent := invitationResult(t, call(h, "POST", workspaceInvitesPath, workspaceInviteBody(revision)))
	read := func() string { return expect(t, call(h, "GET", workspaceInvitesPath, ""), 200) }
	raw := read()
	if sent.MailFailure != "" || !strings.Contains(raw, `"mailFailure":"메일 발송 실패"`) || strings.Contains(raw, "secret") {
		t.Fatal(raw)
	}
	login(t, h, "b", otherToken)
	if got := workspaceInbox(t, h, otherToken); len(got) != 1 || got[0] != sent {
		t.Fatal(got)
	}
	dev := h.developmentLinks
	h.developmentLinks = nil
	if strings.Contains(read(), "mailFailure") {
		t.Fatal("production manager received development diagnostics")
	}
	h.developmentLinks = dev
	h.sendInvitationMail = func(context.Context, catalog.Invitation) error { return nil }
	expect(t, call(h, "POST", workspaceInvitesPath+"/"+sent.ID+"/resend", ""), 200)
	if strings.Contains(read(), "mailFailure") {
		t.Fatal("resend inherited stale diagnostic")
	}
}
