package invitemail

import (
	"context"
	"encoding/json/v2"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"r6/server/internal/catalog"
)

const (
	account = "0123456789abcdef0123456789abcdef"
	to      = "member+team@example.org"
	inviter = "owner@example.org"
	success = `{"success":true,"result":{"message_id":"test","delivered":["member+team@example.org"]}}`
)

func TestProxyConfig(t *testing.T) {
	if c, err := New("", ""); c != nil || err != nil {
		t.Fatal("mail should be disabled when unconfigured")
	}
	for _, bad := range [][2]string{
		{betaProxy, ""}, {"", account}, {betaProxy, "short"}, {betaProxy, "../" + account},
		{betaProxy + "?key=test", account}, {betaProxy + "/client/v4", account},
		{"https://user@r6-beta-email.int.exe.xyz", account}, {"https://api.cloudflare.com", account},
	} {
		if c, err := New(bad[0], bad[1]); err == nil || c != nil {
			t.Error("accepted invalid configuration", bad)
		}
	}
}

func mockProxy(t *testing.T, handle http.HandlerFunc) *Client {
	t.Helper()
	c, err := New("https://r6-beta-email.int.exe.xyz/", account)
	if err != nil {
		t.Fatal(err)
	}
	if c.url != betaProxy+"/client/v4/accounts/"+account+"/email/sending/send" ||
		c.http.Timeout <= 0 || c.http.Timeout > 5*time.Second {
		t.Fatal("unexpected proxy target or timeout")
	}
	server := httptest.NewServer(handle)
	t.Cleanup(server.Close)
	c.url = server.URL + strings.TrimPrefix(c.url, betaProxy)
	return c
}

func TestInvitation(t *testing.T) {
	const name = "연구 <팀> & 기획"
	const message = " 다음 주 워크숍\r\n\r\n<자료> & 일정 "
	c := mockProxy(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.RequestURI() != "/client/v4/accounts/"+account+"/email/sending/send" ||
			r.Header.Get("Content-Type") != "application/json" {
			t.Error("unexpected proxy request")
		}
		for _, key := range []string{"Authorization", "X-Auth-Key", "X-Auth-Email"} {
			if r.Header.Values(key) != nil {
				t.Error("mail client sent credentials", key)
			}
		}
		var msg map[string]string
		if err := json.UnmarshalRead(r.Body, &msg); err != nil || len(msg) != 5 ||
			msg["to"] != to || msg["from"] != "invite@r6.opqr.app" || !strings.Contains(msg["subject"], name) {
			t.Error("unexpected invitation", msg, err)
		}
		for _, s := range []string{inviter, to, "닷빔", "베타 서버", "관리자로 초대", "Google", "조직 관리", "참여", "r6://beta/invitations", ".pkg", "https://github.com/opqrapp/r6/releases"} {
			if !strings.Contains(msg["text"], s) || !strings.Contains(msg["html"], s) {
				t.Error("missing invitation detail", s)
			}
		}
		if !strings.HasPrefix(msg["subject"], "[닷빔 · 베타 서버]") || strings.Contains(msg["text"]+msg["html"], "r6-beta://") {
			t.Error("invitation should use the unified app and name the beta server")
		}
		if !strings.Contains(msg["text"], name) || !strings.Contains(msg["html"], "연구 &lt;팀&gt; &amp; 기획") ||
			strings.Contains(msg["html"], name) || !strings.Contains(msg["html"], `href="r6://beta/invitations"`) {
			t.Error("unexpected rendering")
		}
		if !strings.Contains(msg["text"], "\n\n> 다음 주 워크숍\n> \n> <자료> & 일정\n\n") ||
			!strings.Contains(msg["html"], "<blockquote>다음 주 워크숍<br><br>&lt;자료&gt; &amp; 일정</blockquote>") ||
			strings.Contains(msg["html"], "<자료>") || strings.Contains(msg["subject"], "워크숍") {
			t.Error("message must be safely quoted in the body only")
		}
		io.WriteString(w, success)
	})
	i := catalog.Invitation{Email: to, InviterEmail: inviter, OrganizationName: name, Message: message, Role: catalog.InviteAdmin}
	if err := c.Send(t.Context(), i); err != nil {
		t.Fatal(err)
	}
}

func TestNoInvitationMessage(t *testing.T) {
	for _, message := range []string{"", "  \r\n　"} {
		data, err := new(Client).invitation(catalog.Invitation{Email: to, InviterEmail: inviter, OrganizationName: "팀", Message: message})
		var msg map[string]string
		if err != nil || json.Unmarshal(data, &msg) != nil || strings.Contains(msg["html"], "<blockquote>") ||
			strings.Contains(msg["text"], "\n> ") {
			t.Fatal("blank message should be omitted")
		}
	}
}

func TestDeliveryOutcomes(t *testing.T) {
	for _, tc := range []struct {
		name   string
		status int
		body   string
		ok     bool
	}{
		{"queued", 200, `{"success":true,"result":{"queued":["MEMBER+team@example.org"]}}`, true},
		{"wrong recipient", 200, `{"success":true,"result":{"delivered":["other@example.org"]}}`, false},
		{"bounced", 200, `{"success":true,"result":{"permanent_bounces":["member+team@example.org"]}}`, false},
		{"suppressed", 200, `{"success":true,"result":{"suppressed_recipients":["member+team@example.org"]}}`, false},
		{"failed", 200, strings.Replace(success, "true", "false", 1), false},
		{"missing result", 200, `{"success":true}`, false},
		{"not JSON", 200, "<html>error</html>", false},
		{"oversized", 200, success + strings.Repeat(" ", maxResponse), false},
		{"rate limited", 429, success, false},
		{"redirect", 307, success, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := mockProxy(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path == "/redirect" {
					t.Error("invitation followed a redirect")
				}
				w.Header().Set("Location", "/redirect")
				w.WriteHeader(tc.status)
				io.WriteString(w, tc.body)
			})
			err := c.Send(t.Context(), catalog.Invitation{Email: to, InviterEmail: inviter, OrganizationName: "팀"})
			if (err == nil) != tc.ok || err != nil && strings.Contains(err.Error(), to) {
				t.Fatal("unexpected delivery outcome", err)
			}
		})
	}
}

func TestInvalidOrCanceledInvite(t *testing.T) {
	c := mockProxy(t, func(http.ResponseWriter, *http.Request) {
		t.Error("unexpected mail request")
	})
	for _, bad := range []catalog.Invitation{
		{Email: to + "," + inviter, InviterEmail: inviter, OrganizationName: "팀"},
		{Email: to, InviterEmail: inviter, OrganizationName: "팀\r\nBcc: other@example.org"},
		{Email: to, InviterEmail: "forged\nname", OrganizationName: "팀"},
		{Email: to, InviterEmail: inviter, OrganizationName: strings.Repeat("a", 181)},
		{Email: to, InviterEmail: inviter, OrganizationName: "팀", Message: "secret\x00"},
	} {
		if err := c.Send(t.Context(), bad); err == nil || strings.Contains(err.Error(), "secret") {
			t.Error("invalid email was accepted", bad)
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if err := c.Send(ctx, catalog.Invitation{Email: to, InviterEmail: inviter, OrganizationName: "팀"}); err == nil {
		t.Error("canceled send succeeded")
	}
}

func TestWorkspaceInvitationMail(t *testing.T) {
	for _, tc := range []struct {
		client           Client
		role             catalog.InvitationRole
		permission, link string
	}{
		{Client{}, catalog.InviteEditor, "편집 권한", openApp},
		{Client{token: "dev", app: "example://invitations", callback: "http://127.0.0.1/dev"}, catalog.InviteViewer, "보기 권한", "example://invitations"},
	} {
		i := catalog.Invitation{WorkspaceID: "workspace", WorkspaceName: "자료 <팀>", Email: to, InviterEmail: inviter, Role: tc.role}
		data, err := tc.client.invitation(i)
		var msg map[string]string
		if err != nil || json.Unmarshal(data, &msg) != nil || !strings.Contains(msg["subject"], "‘자료 <팀>’ 워크스페이스 초대") || !strings.Contains(msg["html"], "자료 &lt;팀&gt;") {
			t.Fatal("invalid workspace invitation", err, msg)
		}
		for _, detail := range []string{tc.permission, tc.link, to, inviter, "로그인", "초대를 수락", "참여"} {
			if !strings.Contains(msg["text"], detail) || !strings.Contains(msg["html"], detail) {
				t.Error("missing workspace invitation detail", detail)
			}
		}
		i.Role = catalog.InviteAdmin
		if _, err := tc.client.invitation(i); err == nil {
			t.Fatal("accepted organization role in workspace mail")
		}
	}
}
