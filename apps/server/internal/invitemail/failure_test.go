package invitemail

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func TestFailureDiagnostics(t *testing.T) {
	for _, tc := range []struct {
		status int
		body   string
		want   string
	}{
		{403, `{"errors":[{"code":10208,"message":"email.sending.error.email.recipient_plan_restricted"}]}`, "403 email.sending.error.email.recipient_plan_restricted 10208"},
		{401, `{"errors":[{"code":12345,"message":"secret https://example.org/"}]}`, "401 mail-auth 12345"},
		{403, `{"errors":[{"code":123456789,"message":"email.sending.error.email.secret"}]}`, "403 mail-forbidden"},
		{400, `{"errors":[{"code":"secret","message":"secret"}]}`, "400 mail-http"},
		{429, "secret", "429 mail-limited"},
		{503, "secret", "503 mail-http"},
		{200, `{"success":false,"errors":[{"code":123,"message":"secret"}]}`, "200 mail-provider 123"},
		{200, "secret", "200 mail-response"},
		{200, `{"success":true}`, "200 mail-response"},
		{200, `{"success":true,"result":{"delivered":[]}}`, "200 mail-rejected"},
		{200, `{"success":true,"result":{"permanent_bounces":["secret"]}}`, "200 mail-bounced"},
		{200, `{"success":true,"result":{"suppressed_recipients":["secret"]}}`, "200 mail-suppressed"},
	} {
		resp := &http.Response{StatusCode: tc.status, Body: io.NopCloser(strings.NewReader(tc.body))}
		f := Diagnose(deliveryResult(resp, to))
		if f.Event() != "mail EVENT "+tc.want || strings.Contains(f.Summary(), "secret") {
			t.Fatal(tc.want, f.Event(), f.Summary())
		}
	}
	for key := range titles {
		f := Failure{reason: key, status: 599, code: 999999}
		if len(f.Summary()) > 96 || len("R6LOG "+f.Event()) >= 96 {
			t.Fatal("diagnostic exceeds client limits", key)
		}
	}
	if Diagnose(errors.New("secret")).Event() != "mail EVENT 0 mail-failed" {
		t.Fatal("raw error exposed")
	}
}

func TestRequestDeadline(t *testing.T) {
	c := mockProxy(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected request") })
	ctx, cancel := context.WithTimeout(t.Context(), 0)
	defer cancel()
	err := c.Send(ctx, catalog.Invitation{Email: to, InviterEmail: inviter, OrganizationName: "팀"})
	if Diagnose(err).Event() != "mail EVENT 0 mail-timeout" {
		t.Fatal(err)
	}
}
