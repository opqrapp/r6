// Package invitemail sends organization invitations through the beta mail proxy.
package invitemail

import (
	"bytes"
	"context"
	"encoding/json/v2"
	"errors"
	"fmt"
	"html"
	"io"
	"net/http"
	"net/mail"
	"regexp"
	"strings"
	"time"
	"unicode"

	"r6/server/internal/catalog"
)

const (
	betaProxy   = "https://r6-beta-email.int.exe.xyz"
	openApp     = "r6://beta/invitations"
	downloads   = "https://github.com/opqrapp/r6/releases"
	maxResponse = 64 << 10
)

var accountPattern = regexp.MustCompile(`^[0-9a-fA-F]{32}$`)

type Client struct {
	url  string
	http http.Client
}

// New returns nil without error when mail is disabled. Only the beta proxy
// authenticates requests and the invitation links identify that same server.
func New(endpoint, accountID string) (*Client, error) {
	if endpoint == "" && accountID == "" {
		return nil, nil
	}
	if strings.TrimSuffix(endpoint, "/") != betaProxy || !accountPattern.MatchString(accountID) {
		return nil, errors.New("invalid R6_EMAIL_ENDPOINT or R6_EMAIL_ACCOUNT_ID")
	}
	return &Client{
		url: betaProxy + "/client/v4/accounts/" + accountID + "/email/sending/send",
		http: http.Client{
			Timeout:       5 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}, nil
}

func invitation(i catalog.Invitation) ([]byte, error) {
	to, inviter, organization := i.Email, i.InviterEmail, i.OrganizationName
	if len(to) > 512 || len(inviter) > 512 || len(organization) > 180 ||
		inviter == "" || organization == "" || strings.IndexFunc(inviter, unicode.IsControl) >= 0 ||
		strings.IndexFunc(organization, unicode.IsControl) >= 0 {
		return nil, errors.New("invalid invitation details")
	}
	address, err := mail.ParseAddress(to)
	if err != nil || address.Address != to {
		return nil, errors.New("invalid invitation recipient")
	}
	message, err := catalog.NormalizeInvitationMessage(i.Message)
	if err != nil {
		return nil, err
	}
	role := "멤버"
	if i.Role == catalog.InviteAdmin {
		role = "관리자"
	}
	textIntro := fmt.Sprintf("%s님이 닷빔 베타 서버의 ‘%s’ 조직에 %s로 초대했습니다.", inviter, organization, role)
	htmlIntro := "<p>" + html.EscapeString(textIntro) + "</p>"
	if message != "" {
		textIntro += "\n\n> " + strings.ReplaceAll(message, "\n", "\n> ")
		htmlIntro += "<blockquote>" + strings.ReplaceAll(html.EscapeString(message), "\n", "<br>") + "</blockquote>"
	}
	steps := fmt.Sprintf("Mac에서 닷빔을 열고 베타 서버에서 Google 계정 %s로 로그인하세요. 서버를 전환했다면 앱이 다시 열린 뒤 링크를 한 번 더 여세요. ‘조직 관리’에서 ‘참여’를 누르세요.", to)
	const install = "처음 사용하시면 닷빔의 최신 .pkg 파일을 받아 설치하세요."
	return json.Marshal(map[string]string{
		"from":    "invite@r6.opqr.app",
		"to":      to,
		"subject": "[닷빔 · 베타 서버] ‘" + organization + "’ 조직 초대",
		"text":    textIntro + "\n\n" + steps + "\n" + openApp + "\n\n" + install + "\n" + downloads,
		"html": htmlIntro + "<p>" + html.EscapeString(steps) +
			`</p><p><a href="` + openApp + `">닷빔에서 받은 초대 열기</a></p><p>` + install +
			` <a href="` + downloads + `">설치 파일 받기</a></p>`,
	})
}

// Send reports acceptance for the requested address, not final inbox delivery.
func (c *Client) Send(ctx context.Context, i catalog.Invitation) error {
	payload, err := invitation(i)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.url, bytes.NewReader(payload))
	if err != nil {
		return errors.New("invalid invitation request")
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return errors.New("invitation request failed")
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("invitation request returned HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxResponse+1))
	var reply struct {
		Success bool `json:"success"`
		Result  struct {
			Delivered  []string `json:"delivered"`
			Queued     []string `json:"queued"`
			Bounced    []string `json:"permanent_bounces"`
			Suppressed []string `json:"suppressed_recipients"`
		} `json:"result"`
	}
	if err != nil || len(body) > maxResponse || json.Unmarshal(body, &reply) != nil || !reply.Success {
		return errors.New("invalid invitation response")
	}
	r := reply.Result
	if len(r.Bounced) == 0 && len(r.Suppressed) == 0 &&
		(len(r.Delivered) == 1 && strings.EqualFold(r.Delivered[0], i.Email) ||
			len(r.Queued) == 1 && strings.EqualFold(r.Queued[0], i.Email)) {
		return nil
	}
	return errors.New("invitation recipient not accepted")
}
