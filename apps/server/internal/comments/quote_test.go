package comments

import (
	"strings"
	"testing"

	"golang.org/x/text/unicode/norm"
)

func TestProjectedQuoteMatchesOriginalContext(t *testing.T) {
	const original = "가 일정 확인 · 나 일정 마감"
	const insertion = "👩‍💻 앞입력 "
	start := int64(12)
	s := Segment{Prefix: "가 일정 확인 · 나 ", Quote: "일정", Suffix: " 마감", Start: &start}
	shifted := utf16Units(insertion + s.Prefix)
	for _, tc := range []struct {
		name, body string
		want       int64
	}{
		{"moved", insertion + original, shifted},
		{"prefix only", insertion + "가 일정 확인 · 나 일정 내일", shifted},
		{"suffix only", insertion + "가 일정 확인 · 다 일정 마감", shifted},
		{"ambiguous", insertion + original + original + original, -1},
		{"exact position", original + original, utf16Units(s.Prefix)},
		{"conflicting sides", insertion + "가 일정 확인 · 나 일정 내일, 다시 일정 마감", -1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if got := s.projectedStart(tc.body, ""); got != tc.want {
				t.Fatalf("quote UTF-16 index %d, want %d", got, tc.want)
			}
		})
	}
}

func TestTrimmedQuotePrefersOriginalOffset(t *testing.T) {
	start := int64(2)
	s := Segment{Prefix: "가가", Quote: "가", Suffix: "가가", Start: &start}
	if got := s.projectedStart("가가가가", ""); got != utf16Units(s.Prefix) {
		t.Fatalf("quote moved despite intact prefix, got UTF-16 index %d", got)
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

func TestProjectedQuoteIgnoresPartialCopies(t *testing.T) {
	for _, tc := range []struct {
		name, prefix, quote, suffix, body string
		want                              int64
	}{
		{"pasted emoji", "", "👩", "", "👩‍💻 그림 / 👩", 11},
		{"same left context", "그 ", "👩", "", "그 👩‍💻 그림 / 그 👩", 15},
		{"partial suffix", "", "그", " 👩", "그 👩‍💻 그림 / 그 👩", 13},
		{"regional indicator", "", "🇰", "", "🇰🇷 🇰", 5},
		{"skin tone", "", "🧑", "", "🧑🏽 그림 / 🧑", 10},
		{"both ends partial", "", "❤", "", "❤️ ❤ ❤️", 3},
		{"end of family", "", "👧", "", "👨‍👩‍👧 👧", 9},
		{"partial in original", "1️⃣ ", "1", " 회", "총 1 건", 2},
		{"two remaining", "", "👩", "", "👩‍💻 그림 / 👩 👩", -1},
		{"deleted with distant copy", "그 ", "👩", " 끝", "그  끝 / 👩‍💻 👩", -1},
		{"overlapping copies", "", "aa", "", "xaaa", -1},
		{"empty suffix before long emoji", "", "한", "", strings.Repeat("👩‍", 20) + "👩한", 62},
		// An intact copy of the entire context can still split a grapheme inside it.
		{"partial start in moved context", "🇰", "🇷", " 끝", "앞 🇰🇷 끝", -1},
		{"partial end in moved context", "앞 ", "👩", "\u200d💻 끝", "새 앞 👩‍💻 끝", -1},
		{"whole in moved context", "🇰🇷 ", "👩‍💻", " 끝", "새 🇰🇷 👩‍💻 끝", 7},
	} {
		t.Run(tc.name, func(t *testing.T) {
			start := utf16Units(tc.prefix)
			s := Segment{Prefix: tc.prefix, Quote: tc.quote, Suffix: tc.suffix, Start: &start}
			if got := s.projectedStart(tc.body, ""); got != tc.want {
				t.Fatalf("quote %q in %q at %d, want %d", tc.quote, tc.body, got, tc.want)
			}
		})
	}
}

func TestUnchangedShortSuffixBeforeNewText(t *testing.T) {
	const left = "abcdefghijklm노트 "
	start := utf16Units(left)
	suffix := "앞" + strings.Repeat("한", 13)
	segment := Segment{Start: &start, Prefix: left, Quote: "일정", Suffix: suffix}
	inserted := left + suffix + "확인 "
	body := inserted + segment.Quote + suffix
	if got := segment.projectedStart(body, norm.NFC.String(body)); got != utf16Units(inserted) {
		t.Fatalf("insertion before a surviving quote at %d, got %d", utf16Units(inserted), got)
	}
}

func TestProjectedQuoteAtByteLimit(t *testing.T) {
	const left = "abcdefghijklm노트 "
	const quote = "일정"
	for _, tc := range []struct{ name, suffix, next string }{
		{"emoji", strings.Repeat("🧑🏿‍🚀", 8), "🧑🏿‍🚀"},
		{"spaces", strings.Repeat(" ", contextCharacters), " "},
		{"decomposed", "앞" + strings.Repeat("한", 13), "한"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			tail := tc.suffix + tc.next
			before := quote + tail + " / " + left
			sameLeft := left + quote + " 먼저 / " + left
			for _, trial := range []struct {
				lead, body string
				want       int64
			}{
				{before, before + tail, -1},
				{before, norm.NFC.String(before + tail), -1},
				{before, norm.NFC.String("앞 " + before + tail), -1},
				{sameLeft, "앞 " + sameLeft + tail, -1},
				{before, "앞 " + before + quote + tail, utf16Units("앞 " + before)},
				{left, "앞 " + left + tc.suffix + quote + tail, utf16Units("앞 " + left + tc.suffix)},
			} {
				start := utf16Units(trial.lead)
				segment := Segment{Start: &start, Prefix: left, Quote: quote, Suffix: tc.suffix}
				if got := segment.projectedStart(trial.body, norm.NFC.String(trial.body)); got != trial.want {
					t.Errorf("quote in %q at %d, want %d", trial.body, got, trial.want)
				}
			}
		})
	}
}

func TestProjectedQuoteAfterControlCharacter(t *testing.T) {
	// A combining mark after a tab or newline begins a new character even
	// when normalization groups it with the preceding control character.
	const prefix = "\u0344123456789abcdef"
	const suffix = "abcdefghijklmnop"
	const copyText = "\t" + prefix + "한" + suffix
	for _, tc := range []struct {
		name, body, before, quote, after string
		start                            int64
	}{
		{"after tab", "\t\u0301한!", "\t", "\u0301한", "!", 1},
		{"after newline", "코드\n\u0301한!", "코드\n", "\u0301한", "!", 3},
		{"context after tab", copyText + " / " + copyText, prefix, "한", suffix, 17},
	} {
		t.Run(tc.name, func(t *testing.T) {
			segment := Segment{Start: &tc.start, Prefix: tc.before, Quote: tc.quote, Suffix: tc.after}
			if got := segment.projectedStart(tc.body, norm.NFC.String(tc.body)); got != tc.start {
				t.Fatalf("got UTF-16 index %d, want %d", got, tc.start)
			}
		})
	}
}

func TestAgentSelectionByteRange(t *testing.T) {
	start := int64(4)
	segment := Segment{Quote: "한", Start: &start, Prefix: "🪴 앞", Suffix: " 뒤"}
	for _, body := range []string{"🪴 앞한 뒤", "추가 🪴 앞한 뒤", "🪴 앞한 뒤 🪴 앞한 뒤"} {
		from, end, ok := segment.ByteRange(body)
		if !ok || norm.NFC.String(body[from:end]) != "한" || !strings.HasSuffix(body[:from], "🪴 앞") {
			t.Errorf("did not match %q, got %d %d %v", body, from, end, ok)
		}
	}
	for _, body := range []string{"🪴 앞 뒤", "🪴 앞 뒤 한", "추가 🪴 앞한 뒤 🪴 앞한 뒤"} {
		if _, _, ok := segment.ByteRange(body); ok {
			t.Errorf("matched stale or ambiguous selection in %q", body)
		}
	}
}
