package comments

import (
	"strings"
	"testing"

	"r6/server/internal/canonical"
)

func TestProjectedQuoteAfterRecomposedLead(t *testing.T) {
	const left = "0123456789abcdef"
	const right = "abcdefghijklmnop"
	const full = left + "표" + right
	for _, tc := range []struct{ before, now string }{
		{"각", "각"}, {"각", "각"},
		{"é", "é"}, {"é", "é"},
		{"🪴각é", "🪴각é"}, {"🪴각é", "🪴각é"},
		{"일정", "일정"}, {"이름: é", "이름: é"},
	} {
		start := utf16Units(tc.before + left)
		segment := Segment{Start: &start, Prefix: left, Quote: "표", Suffix: right}
		for _, trial := range []struct {
			body string
			want int64
		}{
			{tc.now + full + " / " + full, utf16Units(tc.now + left)},
			{tc.now + left + right + " / " + full, -1},
			{tc.now + left + right + "표" + right + " / " + full, utf16Units(tc.now + left + right)},
			{"추가한 문장 " + tc.now + full + " / " + full, -1},
		} {
			body := canonical.NFC(trial.body)
			if body == trial.body {
				body = ""
			}
			if got := segment.projectedStart(trial.body, body); got != trial.want {
				t.Errorf("start=%d, %q: got %d, want %d", start, trial.body, got, trial.want)
			}
		}
	}

	// The first match has a decomposed lead of 66 units. The second
	// match has a composed lead of the same length. Neither is certain.
	lead := strings.Repeat("é", 16) + strings.Repeat("é", 17)
	start := int64(66) + utf16Units(left)
	segment := Segment{Start: &start, Prefix: left, Quote: "표", Suffix: right}
	body := lead + full + full
	if got := segment.projectedStart(body, canonical.NFC(body)); got != -1 {
		t.Errorf("ambiguous alternate offsets matched at %d", got)
	}
}

func TestProjectedQuoteWithLongCombiningSequence(t *testing.T) {
	marks := "q" + strings.Repeat("\u0301", 30)
	start := int64(0)
	segment := Segment{Start: &start, Quote: marks + "\u0301\u0327"}
	if got := segment.projectedStart("q\u0327"+strings.Repeat("\u0301", 31), ""); got != 0 {
		t.Errorf("equivalent reordered quote at %d, want 0", got)
	}
	segment.Quote = marks + "\u0301"
	if got := segment.projectedStart(marks+"\u034f\u0301", ""); got != -1 {
		t.Errorf("matched a different quote containing an explicit joiner at %d", got)
	}
}

func TestProjectedQuoteAfterRecomposedShortSuffix(t *testing.T) {
	const left = "검토 "
	start := utf16Units(left)
	suffix := strings.Repeat("한", 7) + "aa"
	next := "q" + strings.Repeat("\u0301", 31)
	// This character fits exactly, so the captured suffix was not truncated.
	if len(suffix)+len(next) != contextBytes {
		t.Fatal("incorrect context boundary")
	}
	segment := Segment{Start: &start, Prefix: left, Quote: "일정", Suffix: suffix}
	before := left + canonical.NFC(suffix) + next
	body := before + segment.Quote + canonical.NFC(suffix)
	if got := segment.projectedStart(body, ""); got != utf16Units(before) {
		t.Errorf("intact quote at %d, want %d", got, utf16Units(before))
	}
}

func TestProjectedQuoteOverlappingSuffix(t *testing.T) {
	const left = "0123456789abcdef"
	const quote = "é"
	const right = quote + "abcdefghijklmno"
	const full = left + quote + right
	const other = " / " + full
	for _, tc := range []struct{ before, now string }{
		{"각", "각"}, {"각", "각"}, {"각", "각"},
	} {
		start := utf16Units(tc.before + left)
		segment := Segment{Start: &start, Prefix: left, Quote: quote, Suffix: right}
		for _, trial := range []struct {
			body string
			want int64
		}{
			{tc.now + full + other, utf16Units(tc.now + left)},
			{tc.now + left + right + other, -1},
			{tc.now + left + right, -1},
			{tc.now + left + right + quote + right + other, utf16Units(tc.now + left + right)},
		} {
			if got := segment.projectedStart(trial.body, canonical.NFC(trial.body)); got != trial.want {
				t.Errorf("start=%d, %q: got %d, want %d", start, trial.body, got, trial.want)
			}
		}
	}
}

func TestProjectedQuoteWithShortOverlappingSuffix(t *testing.T) {
	const left = "0123456789abc계획 "
	const quote = "일정"
	const right = quote + " 확인"
	for _, before := range []string{"", left + quote + right + " / "} {
		start := utf16Units(before + left)
		segment := Segment{Start: &start, Prefix: left, Quote: quote, Suffix: right}
		want := start
		if before != "" {
			want = -1
		}
		if got := segment.projectedStart(before+left+right, ""); got != want {
			t.Errorf("prior copy %q: got %d, want %d", before, got, want)
		}
	}
}

func TestProjectedQuotePartialSuffixAndTrimmedRow(t *testing.T) {
	const left = "0123456789abcdef"
	const quote = "é"
	const right = "éabcdefghijklmn👩"
	start := utf16Units(left)
	for _, tc := range []struct{ label, suffix, lead string }{
		{"extended final emoji", right, left + right + "\u200d💻 / " + left},
		{"pasted short suffix", "éabc", left + "éabc"},
		{"trimmed prefix", right, left[4:]},
	} {
		segment := Segment{Start: &start, Prefix: left, Quote: quote, Suffix: tc.suffix}
		body := tc.lead + quote + tc.suffix
		if got := segment.projectedStart(body, ""); got != utf16Units(tc.lead) {
			t.Errorf("%s: got %d want %d", tc.label, got, utf16Units(tc.lead))
		}
	}
}
