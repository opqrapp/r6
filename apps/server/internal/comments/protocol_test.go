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
