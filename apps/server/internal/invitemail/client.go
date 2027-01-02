// Package invitemail sends organization and workspace invitations.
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

var ErrRejected = errors.New("invitation recipient not accepted")

var accountPattern = regexp.MustCompile(`^[0-9a-fA-F]{32}$`)

var tokenPattern = regexp.MustCompile(`^[!-~]+$`)

type Client struct {
	token, app, callback string
	url                  string
	http                 http.Client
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
	return newClient(betaProxy, accountID), nil
}

// NewDevelopment uses the fixed Cloudflare endpoint and links from the sync helper.
func NewDevelopment(accountID, token, app, callback string) (*Client, error) {
	if !accountPattern.MatchString(accountID) || !tokenPattern.MatchString(token) {
		return nil, errors.New("invalid development email credentials")
	}
	c := newClient("https://api.cloudflare.com", accountID)
	c.token, c.app, c.callback = token, app, callback
	return c, nil
}

func newClient(endpoint, accountID string) *Client {
	return &Client{
		url: endpoint + "/client/v4/accounts/" + accountID + "/email/sending/send",
		http: http.Client{
			Timeout:       5 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}
}

func (c *Client) invitation(i catalog.Invitation) ([]byte, error) {
	to, inviter := i.Email, i.InviterEmail
	name, kind, maxName := i.OrganizationName, "조직", 180
	if i.WorkspaceID != "" {
		name, kind, maxName = i.WorkspaceName, "워크스페이스", 255
	}
	if len(to) > 512 || len(inviter) > 512 || len(name) > maxName ||
		inviter == "" || name == "" || strings.IndexFunc(inviter, unicode.IsControl) >= 0 ||
		strings.IndexFunc(name, unicode.IsControl) >= 0 {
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
	server := "베타 서버"
	if c.token != "" {
		server = "개발 서버"
	}
	subject := fmt.Sprintf("[닷빔 · %s] ‘%s’ %s 초대", server, name, kind)
	role := "멤버로"
	if i.Role == catalog.InviteAdmin {
		role = "관리자로"
	}
	if i.WorkspaceID != "" {
		switch i.Role {
		case catalog.InviteViewer:
			role = "보기 권한으로"
		case catalog.InviteEditor:
			role = "편집 권한으로"
		default:
			return nil, errors.New("invalid workspace invitation role")
		}
	}
	textIntro := fmt.Sprintf("%s님이 닷빔 %s의 ‘%s’ %s에 %s 초대했습니다.", inviter, server, name, kind, role)
	if i.WorkspaceID != "" {
		textIntro += " 로그인한 뒤 초대를 수락해야 워크스페이스에 접근할 수 있습니다."
	}
	htmlIntro := "<p>" + html.EscapeString(textIntro) + "</p>"
	if message != "" {
		textIntro += "\n\n> " + strings.ReplaceAll(message, "\n", "\n> ")
		htmlIntro += "<blockquote>" + strings.ReplaceAll(html.EscapeString(message), "\n", "<br>") + "</blockquote>"
	}
	if c.token != "" {
		steps := fmt.Sprintf("초대를 보낸 Mac에서 동기화용 개발 앱을 열고 초대받은 Google 계정 %s로 로그인하세요. ‘조직 관리’에서 ‘참여’를 누르세요.", to)
		const fallback = "웹메일에서 첫 링크가 열리지 않으면 개발 앱을 실행한 뒤 아래 링크를 누르세요."
		return json.Marshal(map[string]string{
			"from":    "invite@r6.opqr.app",
			"to":      to,
			"subject": subject,
			"text":    textIntro + "\n\n" + steps + "\n" + c.app + "\n\n" + fallback + "\n" + c.callback,
			"html": htmlIntro + "<p>" + html.EscapeString(steps) +
				`</p><p><a href="` + html.EscapeString(c.app) + `">개발 앱에서 받은 초대 열기</a><br>` + html.EscapeString(c.app) + `</p><p>` + fallback +
				`</p><p><a href="` + html.EscapeString(c.callback) + `">실행 중인 개발 앱에서 열기</a></p>`,
		})
	}
	steps := fmt.Sprintf("Mac에서 닷빔을 열고 베타 서버에서 Google 계정 %s로 로그인하세요. 서버를 전환했다면 앱이 다시 열린 뒤 링크를 한 번 더 여세요. ‘조직 관리’에서 ‘참여’를 누르세요.", to)
	const install = "처음 사용하시면 닷빔의 최신 .pkg 파일을 받아 설치하세요."
	return json.Marshal(map[string]string{
		"from":    "invite@r6.opqr.app",
		"to":      to,
		"subject": subject,
		"text":    textIntro + "\n\n" + steps + "\n" + openApp + "\n\n" + install + "\n" + downloads,
		"html": htmlIntro + "<p>" + html.EscapeString(steps) +
			`</p><p><a href="` + openApp + `">닷빔에서 받은 초대 열기</a></p><p>` + install +
			` <a href="` + downloads + `">설치 파일 받기</a></p>`,
	})
}

// Send reports acceptance for the requested address, not final inbox delivery.
func (c *Client) Send(ctx context.Context, i catalog.Invitation) error {
	payload, err := c.invitation(i)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.url, bytes.NewReader(payload))
	if err != nil {
		return errors.New("invalid invitation request")
	}
	req.Header.Set("Content-Type", "application/json")
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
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
	return ErrRejected
}
