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

func TestProjectedQuoteAfterDecomposedTextOutsideContext(t *testing.T) {
	const lead = "하나 "
	const before = "0123456789abcdef"
	const after = "abcdefghijklmnop"
	const second = " / " + before + "한" + after
	start := int64(21) // Five UTF-16 units before the 16-character context.
	s := Segment{Prefix: before, Quote: "한", Suffix: after, Start: &start}
	body := lead + before + "한" + after + second
	normalized := "하나 " + before + "한" + after + second
	if got := s.projectedStart(body, normalized); got != start {
		t.Fatalf("matched the wrong occurrence at %d, want %d", got, start)
	}
	removed := lead + before + after + second
	if got := s.projectedStart(removed, "하나 "+before+after+second); got != -1 {
		t.Fatalf("deleted quote moved to the other occurrence at %d", got)
	}
}

func TestProjectedQuoteAtOldOffsetInsideShiftedGap(t *testing.T) {
	// A four-character insertion puts the earlier 한 in the captured prefix
	// at the deleted selection's original offset. The distant 한 건 is unrelated.
	start := int64(20)
	s := Segment{Prefix: "abcdefghijkl한xyz", Quote: "한", Suffix: " 건", Start: &start}
	if got := s.projectedStart("추가문장한 건 abcdefghijkl한xyz 건", ""); got != -1 {
		t.Fatalf("deleted quote was attached to the other occurrence at %d", got)
	}
}

func TestProjectedQuoteRequiresWholeGraphemes(t *testing.T) {
	const prefix = "검토 "
	start := utf16Units(prefix)
	for _, tc := range []struct{ quote, current string }{
		{"👩", "👩🏽‍💻"},
		{"👧", "👨‍👩‍👧"},
		{"❤", "❤️"},
		{"1", "1️⃣"},
	} {
		s := Segment{Prefix: prefix, Quote: tc.quote, Suffix: "!", Start: &start}
		if got := s.projectedStart(prefix+tc.current+"!", ""); got != -1 {
			t.Errorf("partial quote %q matched in %q at %d", tc.quote, tc.current, got)
		}
		s.Quote = tc.current
		if got := s.projectedStart(prefix+tc.current+"!", ""); got != start {
			t.Errorf("whole quote %q moved to %d", tc.current, got)
		}
	}
}

func TestProjectedQuoteCountsGraphemesInContext(t *testing.T) {
	const prefix = "검토 "
	const suffix = "🧑🏿‍🚀🧑🏿‍🚀🧑🏿‍🚀🧑🏿‍🚀"
	start := utf16Units(prefix)
	s := Segment{Prefix: prefix, Quote: "일정", Suffix: suffix, Start: &start}
	// An insertion begins with four characters that occupy 16 Unicode scalars.
	before := prefix + suffix + "추가 "
	if got := s.projectedStart(before+s.Quote+suffix, ""); got != utf16Units(before) {
		t.Fatalf("short suffix hid the surviving quote at %d, got %d", utf16Units(before), got)
	}
}
