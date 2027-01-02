package invitemail

import (
	"context"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
)

// Failure never carries raw provider messages, identifiers, URLs or transport errors.
type Failure struct {
	reason string
	status int
	code   int
}

var (
	ErrConfig        = Failure{reason: "mail-config"}
	ErrConfigTimeout = Failure{reason: "mail-config-timeout"}
	ErrCredentials   = Failure{reason: "mail-credentials"}
	ErrRejected      = Failure{reason: "mail-rejected", status: http.StatusOK}
	ErrRecord        = Failure{reason: "mail-record"}
)

var titles = map[string]string{
	"mail-config":         "fnox 설정 읽기 실패",
	"mail-config-timeout": "fnox 설정 읽기 시간 초과",
	"mail-credentials":    "메일 계정 ID 또는 토큰 형식 오류",
	"mail-prepare":        "초대 메일 작성 오류",
	"mail-request":        "메일 요청 생성 실패",
	"mail-timeout":        "메일 전송 시간 초과",
	"mail-network":        "메일 서버 연결 실패",
	"mail-read":           "메일 응답 읽기 실패",
	"mail-read-timeout":   "메일 응답 읽기 시간 초과",
	"mail-response":       "잘못된 메일 응답",
	"mail-http":           "메일 서비스 HTTP 오류",
	"mail-auth":           "메일 서비스 인증 실패",
	"mail-forbidden":      "메일 서비스 접근 거부",
	"mail-limited":        "발송 요청 횟수 제한",
	"mail-provider":       "메일 서비스 요청 거절",
	"mail-rejected":       "수신자 접수 거절",
	"mail-bounced":        "메일 영구 반송",
	"mail-suppressed":     "수신자 발송 억제",
	"mail-record":         "발송 상태 저장 실패",
	"mail-failed":         "메일 발송 실패",
	// Exact REST error keys only. https://developers.cloudflare.com/email-service/api/send-emails/rest-api/
	"email.sending.error.invalid_request_schema":          "발송 요청 형식 오류",
	"email.sending.error.email.too_big":                   "메일 크기 초과",
	"email.sending.error.email.no_content_length":         "메일 크기 정보 누락",
	"email.sending.error.email.invalid":                   "메일 내용 오류",
	"email.sending.error.email.recipient_suppressed":      "발송 억제 대상",
	"email.sending.error.authentication.unauthorized":     "메일 API 토큰 인증 실패",
	"email.sending.error.authentication.bad_token_type":   "메일 API 토큰 종류 오류",
	"email.sending.error.authentication.forbidden":        "메일 토큰 발송 권한 없음",
	"email.sending.error.authentication.not_entitled":     "메일 서비스 사용 권한 없음",
	"email.sending.error.email.sending_disabled":          "계정 또는 도메인 발송 꺼짐",
	"email.sending.error.email.sender_not_configured":     "발신 도메인 미설정",
	"email.sending.error.email.account_suspended":         "계정 발송 정지",
	"email.sending.error.email.recipient_plan_restricted": "요금제상 인증된 수신자만 허용",
	"email.sending.error.not_found":                       "메일 서비스 대상 없음",
	"email.sending.error.email.sending_not_ready":         "발신 도메인 설정 진행 중",
	"email.sending.error.throttled":                       "발송 요청 횟수 제한",
	"email.sending.error.internal_server":                 "메일 서비스 내부 오류",
	"email.sending.error.not_implemented":                 "메일 서비스 미지원 기능",
	"email.sending.error.authentication.upstream":         "메일 인증 서비스 장애",
}

func (f Failure) Error() string { return f.reason }

func Diagnose(err error) Failure {
	if f, ok := errors.AsType[Failure](err); ok && titles[f.reason] != "" {
		return f
	}
	return Failure{reason: "mail-failed"}
}

func (f Failure) Event() string {
	event := fmt.Sprintf("mail EVENT %d %s", f.status, f.reason)
	if f.code != 0 {
		event += fmt.Sprintf(" %d", f.code)
	}
	return event
}

func (f Failure) Summary() string {
	text := titles[f.reason]
	if f.status != 0 {
		text += fmt.Sprintf(" · HTTP %d", f.status)
	}
	if f.code != 0 {
		text += fmt.Sprintf(" · CF %d", f.code)
	}
	return text
}

func timedOut(err error) bool {
	var e net.Error
	return errors.Is(err, context.DeadlineExceeded) || errors.As(err, &e) && e.Timeout()
}

func providerFailure(status int, raw []jsontext.Value) Failure {
	f := Failure{status: status, reason: "mail-http"}
	switch status {
	case http.StatusOK:
		f.reason = "mail-provider"
	case http.StatusUnauthorized:
		f.reason = "mail-auth"
	case http.StatusForbidden:
		f.reason = "mail-forbidden"
	case http.StatusTooManyRequests:
		f.reason = "mail-limited"
	}
	var first struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	if len(raw) > 0 && json.Unmarshal(raw[0], &first) == nil {
		if first.Code > 0 && first.Code <= 999999 {
			f.code = first.Code
		}
		if strings.HasPrefix(first.Message, "email.sending.error.") && titles[first.Message] != "" {
			f.reason = first.Message
		}
	}
	return f
}

func deliveryResult(resp *http.Response, recipient string) error {
	status := resp.StatusCode
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxResponse+1))
	if err != nil {
		if timedOut(err) {
			return Failure{reason: "mail-read-timeout", status: status}
		}
		return Failure{reason: "mail-read", status: status}
	}
	var reply struct {
		Success *bool            `json:"success"`
		Errors  []jsontext.Value `json:"errors"`
		Result  *struct {
			Delivered  []string `json:"delivered"`
			Queued     []string `json:"queued"`
			Bounced    []string `json:"permanent_bounces"`
			Suppressed []string `json:"suppressed_recipients"`
		} `json:"result"`
	}
	if len(body) > maxResponse || json.Unmarshal(body, &reply) != nil {
		if status != http.StatusOK {
			return providerFailure(status, nil)
		}
		return Failure{reason: "mail-response", status: status}
	}
	if status != http.StatusOK || len(reply.Errors) != 0 || reply.Success != nil && !*reply.Success {
		return providerFailure(status, reply.Errors)
	}
	r := reply.Result
	if reply.Success == nil || r == nil {
		return Failure{reason: "mail-response", status: status}
	}
	switch {
	case len(r.Bounced) != 0:
		return Failure{reason: "mail-bounced", status: status}
	case len(r.Suppressed) != 0:
		return Failure{reason: "mail-suppressed", status: status}
	case len(r.Delivered) == 1 && strings.EqualFold(r.Delivered[0], recipient),
		len(r.Queued) == 1 && strings.EqualFold(r.Queued[0], recipient):
		return nil
	default:
		return ErrRejected
	}
}
