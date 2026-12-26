package main

import (
	"fmt"
	"testing"
	"unicode/utf16"

	"golang.org/x/text/unicode/norm"
)

func TestReinvitedCommentUsesCanonicalQuoteAtCurrentUTF16Offset(t *testing.T) {
	const prefix = "👨‍👩‍👧‍👦 회의 "
	const suffix = " 건 👩🏾‍🚀"
	const quote = "한"
	expanded := norm.NFD.String
	length := func(s string) int64 { return int64(len(utf16.Encode([]rune(s)))) }
	for _, tc := range []struct {
		name, before, text, current string
		want                        int64
	}{
		{"decomposed with distant literal", prefix, quote, prefix + expanded(quote) + suffix + " / 한", length(prefix)},
		{"expanded context", prefix, quote, expanded(prefix + quote + suffix), length(expanded(prefix))},
		{"shortened context", expanded(prefix), expanded(quote), prefix + quote + suffix, length(prefix)},
		{"moved", prefix, quote, "🌱" + expanded(prefix+quote+suffix) + " / 한", length("🌱" + expanded(prefix))},
		{"deleted", prefix, quote, expanded(prefix + suffix), -1},
		{"partial syllable", prefix, "하", expanded(prefix + quote + suffix), -1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h := serve(t, t.TempDir())
			guest := login(t, h, "b", otherToken)
			initial := line(20, 0, tc.before+tc.text+suffix)
			expect(t, call(h, "POST", changes, op(1, document(10, 0, initial))), 200)
			post := fmt.Sprintf(`{"id":%q,"threadID":%q,"documentID":%q,"body":"논의",
				"anchor":{"segments":[{"rowID":%q,"start":%d,"quote":%q,"prefix":%q,"suffix":%q}]}}`,
				uid(30), uid(30), uid(10), uid(20), length(tc.before), tc.text, tc.before, suffix)
			expect(t, call(h, "POST", commentsPath, post), 200)
			path := documentCollaborators(10)
			invite := shareRequest(guest.Email, "viewer")
			expect(t, call(h, "PUT", path, invite), 200)
			expect(t, call(h, "DELETE", path+"/"+guest.UserID, ""), 200)
			expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, tc.current)))), 200)
			expect(t, call(h, "PUT", path, invite), 200)
			alias := spaces + "/" + guestWorkspace(t, h, otherToken).ID
			page := commentPageAt(t, h, otherToken, alias+"/comments", 0)
			got := page.Events[0].Anchor.Segments[0]
			if got.Prefix != "" || got.Suffix != "" {
				t.Fatal("exposed pre-invitation context")
			}
			if tc.want < 0 {
				if got.RowID != uid(30) || got.Quote != "이전 인용 비공개" {
					t.Fatalf("unexpected visible quote %+v", got)
				}
			} else if got.RowID != uid(20) || got.Quote != tc.text || *got.Start != tc.want {
				t.Fatalf("got %q at %d, want %q at %d", got.Quote, *got.Start, tc.text, tc.want)
			}
		})
	}
}
