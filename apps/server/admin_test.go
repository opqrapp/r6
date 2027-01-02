package main

import (
	"encoding/json/v2"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestServerAdminIsIndependentOfOrganizationRole(t *testing.T) {
	t.Setenv("R6_ADMIN_EMAILS", " B@Example.invalid, other@example.invalid ")
	h := serve(t, t.TempDir())
	login(t, h, "b", otherToken)
	t.Setenv("R6_ADMIN_EMAILS", "a@example.invalid")
	expect(t, requestAs(h, "", "GET", "/v1/admin", ""), 401)
	expect(t, call(h, "GET", "/v1/admin", ""), 403)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, requestAs(h, otherToken, "GET", workspaceInvitesPath, ""), 404)
	expect(t, requestAs(h, otherToken, "GET", "/v1/admin?user=a", ""), 400)
	for _, tc := range []struct {
		token, path string
		allowed     bool
	}{
		{testToken, "/v1/me?sharing=1", false},
		{otherToken, "/v1/me", false},
		{otherToken, "/v1/me?sharing=1", true},
	} {
		raw := expect(t, requestAs(h, tc.token, "GET", tc.path, ""), 200)
		if strings.Contains(raw, `"serverAdmin":true`) != tc.allowed {
			t.Fatalf("unexpected profile capability for %s", tc.path)
		}
	}
	var page adminPage
	raw := expect(t, requestAs(h, otherToken, "GET", "/v1/admin", ""), 200)
	if err := json.Unmarshal([]byte(raw), &page); err != nil || page.Total != 2 ||
		!slices.Equal(page.Accounts, []string{"a@example.invalid", "b@example.invalid"}) ||
		page.MailConfigured || page.ServerLogs || strings.Contains(raw, "other@example.invalid") ||
		strings.Contains(raw, "userID") || strings.Contains(raw, "token") {
		t.Fatal("unexpected admin response", err, raw)
	}
	expect(t, requestAs(h, otherToken, "DELETE", "/v1/session", ""), 204)
	expect(t, requestAs(h, otherToken, "GET", "/v1/admin", ""), 401)
}

func TestServerAdminBindsExistingAccountAndRejectsAddressReuse(t *testing.T) {
	root := t.TempDir()
	t.Setenv("R6_ADMIN_EMAILS", "")
	first := serve(t, root)
	expect(t, call(first, "GET", "/v1/admin", ""), 403)
	t.Setenv("R6_ADMIN_EMAILS", "A@example.invalid")
	h := serve(t, root)
	expect(t, call(h, "GET", "/v1/admin", ""), 200)
	loginAs := func(sub, email, token string) {
		now := time.Now()
		if _, err := h.catalog.Login(t.Context(), sub, email, token, now, now.Add(time.Hour)); err != nil {
			t.Fatal(err)
		}
	}
	loginAs("other", "a@example.invalid", otherToken)
	expect(t, call(h, "GET", "/v1/admin", ""), 403)
	expect(t, requestAs(h, otherToken, "GET", "/v1/admin", ""), 403)
	loginAs("a", "now@example.invalid", thirdToken)
	h = serve(t, root)
	expect(t, call(h, "GET", "/v1/admin", ""), 403)
	expect(t, requestAs(h, otherToken, "GET", "/v1/admin", ""), 403)
	loginAs("other", "", "fourth-test-session-only-for-fixtures")
	loginAs("a", "a@example.invalid", "fifth-test-session-only-for-fixtures")
	expect(t, call(h, "GET", "/v1/admin", ""), 200)
	t.Setenv("R6_ADMIN_EMAILS", "")
	expect(t, call(serve(t, root), "GET", "/v1/admin", ""), 403)
}

func TestServerAdminConfigurationFailsClosed(t *testing.T) {
	for _, raw := range []string{"", "*@example.invalid", "a@example.invalid,", "a@example.invalid, missing-domain", "bad;@example.invalid"} {
		if len(serverAdminEmails(raw)) != 0 {
			t.Fatal("malformed configuration enabled admin access")
		}
	}
	t.Setenv("R6_ADMIN_EMAILS", "worktree@example.invalid")
	local, err := newHandler(t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	if err = local.open(); err != nil {
		t.Fatal(err)
	}
	defer local.catalog.Close()
	login(t, local, "worktree", testToken)
	expect(t, call(local, "GET", "/v1/admin", ""), 404)
}
