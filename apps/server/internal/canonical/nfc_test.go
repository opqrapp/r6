package canonical

import (
	"strings"
	"testing"
)

func TestNFCOverStreamSafeLimit(t *testing.T) {
	marks := strings.Repeat("\u0301", 31)
	low := strings.Repeat("\u0334", 31)
	for _, tc := range []struct{ input, want string }{
		// Reorder a late mark before the first composition.
		{"A" + marks + "\u0323", "Ạ" + marks},
		// A mark in an earlier class permits composition, an equal class blocks it.
		{"A" + low + "\u030a", "Å" + low},
		{"x" + marks + "\u0308", "x" + marks + "\u0308"},
		// A user-provided joiner separates the runs even if both need reordering.
		{marks + "\u0327\u034f" + marks + "\u0327", "\u0327" + marks + "\u034f\u0327" + marks},
		{"🪐" + marks + "\U0001d165", "🪐\U0001d165" + marks},
		{"한" + marks + "\u0327", "한\u0327" + marks},
		{"가" + marks + "ᆨ", "가" + marks + "ᆨ"},
	} {
		const prefix = "한 글 👩🏾‍🚀 "
		const suffix = " 日本語"
		for _, context := range []string{"", prefix} {
			want := context + tc.want + suffix
			got := NFC(context + tc.input + suffix)
			if got != want || NFC(got) != got {
				t.Errorf("got %+q, want stable %+q", got, want)
			}
		}
	}
}
