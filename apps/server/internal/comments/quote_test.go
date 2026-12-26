package comments

import "testing"

func TestProjectedQuoteMatchesOriginalContext(t *testing.T) {
	const original = "가 일정 확인 · 나 일정 마감"
	const insertion = "👩‍💻 앞입력 "
	start := int64(12)
	s := Segment{Prefix: "가 일정 확인 · 나 ", Quote: "일정", Suffix: " 마감", Start: &start}
	shifted := len(insertion + s.Prefix)
	for _, tc := range []struct {
		name, body string
		want       int
	}{
		{"moved", insertion + original, shifted},
		{"prefix only", insertion + "가 일정 확인 · 나 일정 내일", shifted},
		{"suffix only", insertion + "가 일정 확인 · 다 일정 마감", shifted},
		{"ambiguous", insertion + original + original + original, -1},
		{"exact position", original + original, len(s.Prefix)},
		{"conflicting sides", insertion + "가 일정 확인 · 나 일정 내일, 다시 일정 마감", -1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if got := s.snapshotIndex(tc.body); got != tc.want {
				t.Fatalf("quote byte index %d, want %d", got, tc.want)
			}
		})
	}
}

func TestTrimmedQuotePrefersOriginalOffset(t *testing.T) {
	start := int64(2)
	s := Segment{Prefix: "가가", Quote: "가", Suffix: "가가", Start: &start}
	if got := s.snapshotIndex("가가가가"); got != len(s.Prefix) {
		t.Fatalf("quote moved despite intact prefix, got byte index %d", got)
	}
}
