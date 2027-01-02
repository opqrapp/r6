package feedback

import (
	"encoding/json/v2"
	"fmt"
	"strings"
)

func issueMarker(receipt string) string { return "<!-- dotbeam-feedback " + receipt + " -->" }

// Indenting every line keeps arbitrary Markdown, remote images, mentions and
// nested code fences in the report literal. Only the links generated below are live.
func issueLiteral(value string) string {
	value = strings.ReplaceAll(value, "\r\n", "\n")
	value = strings.ReplaceAll(value, "\r", "\n")
	return "    " + strings.ReplaceAll(value, "\n", "\n    ") + "\n\n"
}

func issuePayload(env Environment, issue Issue) ([]byte, error) {
	label := map[Category]string{
		Unspecified: "피드백", Bug: "오류", Performance: "속도", Idea: "기능 제안", Other: "기타",
	}[Category(issue.Category)]
	if label == "" || !strings.HasPrefix(issue.Receipt, "FB-") {
		return nil, ErrInvalid
	}
	var body strings.Builder
	fmt.Fprintf(&body, "%s\n\n### 피드백 원문\n\n%s", issueMarker(issue.Receipt), issueLiteral(issue.Message))
	for _, field := range []struct{ key, title string }{
		{"app", "앱"}, {"device", "기기"}, {"display", "디스플레이"},
		{"system", "Mac 전체"}, {"process", "닷빔 현재"}, {"editor", "편집 환경"},
		{"sync", "저장 및 동기화"}, {"note", "활성 노트"}, {"history", "닷빔 직전 30초"},
	} {
		if value := issue.Diagnostics[field.key]; value != "" {
			fmt.Fprintf(&body, "**%s**\n\n%s", field.title, issueLiteral(value))
		}
	}
	if issue.hasFiles() {
		if !env.valid() || !validAttachmentReceipt(issue.Receipt) {
			return nil, ErrInvalid
		}
		prefix := "../blob/main/" + attachmentDir(env, issue.Receipt)
		body.WriteString("### GitHub 첨부 파일\n\n")
		if len(issue.PhotoPNG) > 0 {
			fmt.Fprintf(&body, "![닷빔 창 캡처](%s%s?raw=true)\n\n[화면 캡처 원본 (PNG)](%s%s)\n\n", prefix, screenshot, prefix, screenshot)
		}
		if len(issue.PerformanceCSV) > 0 {
			fmt.Fprintf(&body, "[직전 30초 성능 데이터 (CSV)](%s%s)\n\n", prefix, performanceFile)
		}
	}
	if env != Dev && (issue.PhotoURL != "" || issue.TextURL != "") {
		body.WriteString("### 첨부 · 담당자 인증 필요 · 접수 후 14일간 열람 가능\n\n")
		if issue.PhotoURL != "" {
			fmt.Fprintf(&body, "- [닷빔 창 사진](%s)\n", issue.PhotoURL)
		}
		if issue.TextURL != "" {
			fmt.Fprintf(&body, "- [활성 노트의 보이는 글자](%s)\n", issue.TextURL)
		}
	}
	return json.Marshal(map[string]string{
		"title": fmt.Sprintf("[%s] [%s] macOS · %s", env, label, issue.Receipt),
		"body":  body.String(),
	})
}
