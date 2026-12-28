package comments

import (
	"encoding/json/v2"
	"errors"
	"fmt"
	"strings"
	"testing"
)

func TestMaximumSelectionAndWireSize(t *testing.T) {
	id := func(n int) string { return fmt.Sprintf("A0000000-0000-4000-8000-%012d", n) }
	limit := int64(64 << 20)
	p := Post{
		ID: id(1), ThreadID: id(1), DocumentID: id(2), Anchor: &Anchor{},
		Body: strings.Repeat("\n", maxText-1) + "x",
	}
	for n := range 64 {
		p.Anchor.Segments = append(p.Anchor.Segments, Segment{
			RowID: id(100 + n), Start: &limit, Quote: strings.Repeat(`"`, maxText/64),
			Prefix: strings.Repeat("\t", 128), Suffix: strings.Repeat(`\`, 128),
		})
	}
	for n := range 16 {
		p.Mentions = append(p.Mentions, id(300+n))
	}
	if err := p.Validate(); err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(p)
	if err != nil || len(raw) > MaxRequest {
		t.Fatalf("maximum valid selection cannot be sent: %d bytes, %v", len(raw), err)
	}
	p.Mentions = append(p.Mentions, id(316))
	if !errors.Is(p.Validate(), ErrTooLarge) {
		t.Fatal("accepted more than 16 mentions")
	}
	p.Mentions = nil
	p.Anchor.Segments = append(p.Anchor.Segments, Segment{RowID: id(165), Start: &limit, Quote: "x"})
	if !errors.Is(p.Validate(), ErrTooLarge) {
		t.Fatal("accepted more than 64 rows")
	}
	p.Anchor.Segments = nil
	if !errors.Is(p.Validate(), ErrInvalid) {
		t.Fatal("accepted empty anchor")
	}
}

func TestMentionRangeBounds(t *testing.T) {
	id := func(n int) string { return fmt.Sprintf("A0000000-0000-4000-8000-%012d", n) }
	p := Post{ID: id(1), ThreadID: id(2), DocumentID: id(3), Mentions: []string{id(4)}}
	for _, test := range []struct {
		body          string
		start, length int
		valid         bool
	}{
		{"🥝 @한", 3, 2, true},
		{"🥝 @한", 1, 2, false},
		{"@🥝", 0, 2, false},
		{"@🥝", 0, 3, true},
		{"@한\u200b글", 0, 4, false},
		{"@한\u3000글", 0, 4, false},
		{"@a\nb", 0, 4, false},
		{"@" + strings.Repeat("a", 512), 0, 513, true},
		{"@" + strings.Repeat("a", 513), 0, 514, false},
	} {
		p.Body = test.body
		p.MentionRanges = [][3]int{{test.start, test.length, 0}}
		if err := p.Validate(); (err == nil) != test.valid {
			t.Fatalf("body %q, range %v: %v", p.Body, p.MentionRanges, err)
		}
	}

	// Recipient order need not follow text order, and one person may be picked twice.
	p.Body = strings.Repeat("@a ", 17)
	p.MentionRanges = [][3]int{{0, 2, 15}}
	p.Mentions = nil
	for i := range 16 {
		p.Mentions = append(p.Mentions, id(100+i))
		p.MentionRanges = append(p.MentionRanges, [3]int{3 * (i + 1), 2, i})
	}
	if err := p.Validate(); err != nil {
		t.Fatal(err)
	}
	p.MentionRanges = p.MentionRanges[2:]
	if !errors.Is(p.Validate(), ErrInvalid) {
		t.Fatal("accepted a missing recipient")
	}
}

func TestAgentMentionLimit(t *testing.T) {
	id := func(n int) string { return fmt.Sprintf("A0000000-0000-4000-8000-%012d", n) }
	p := Post{ID: id(1), ThreadID: id(2), DocumentID: id(3), AgentRevisions: map[string]string{}}
	for i := range 16 {
		p.MentionRanges = append(p.MentionRanges, [3]int{len(p.Body), 2, i})
		p.Body += "@a "
		p.Mentions = append(p.Mentions, id(100+i))
		p.AgentRevisions[id(100+i)] = id(200 + i)
	}
	if err := p.Validate(); err != nil {
		t.Fatal(err)
	}
	p.AgentRevisions[id(116)] = id(216)
	if !errors.Is(p.Validate(), ErrInvalid) {
		t.Fatal("accepted an agent outside the recipient list")
	}
	p.Mentions = append(p.Mentions, id(116))
	p.MentionRanges = append(p.MentionRanges, [3]int{len(p.Body), 2, 16})
	p.Body += "@a"
	if !errors.Is(p.Validate(), ErrTooLarge) {
		t.Fatal("expected the same limit for agents and other recipients")
	}
}

func TestLegacyCommentEncoding(t *testing.T) {
	// Commit compares the exact stored bytes, including field order.
	const old = `{"id":"A0000000-0000-4000-8000-000000000001","threadID":"A0000000-0000-4000-8000-000000000002","documentID":"A0000000-0000-4000-8000-000000000003","body":"@min","mentions":["A0000000-0000-4000-8000-000000000004"]}`
	var p Post
	if err := json.Unmarshal([]byte(old), &p); err != nil || p.Validate() != nil {
		t.Fatal("legacy payload rejected", err)
	}
	p.MentionRanges = [][3]int{}
	if encoded, err := json.Marshal(p); err != nil || string(encoded) != old {
		t.Fatalf("legacy bytes changed: %s, %v", encoded, err)
	}
}
