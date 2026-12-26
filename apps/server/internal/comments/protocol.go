// Package comments keeps selection discussions independent of document revisions.
package comments

import (
	"errors"
	"strings"
	"time"
	"unicode"

	"github.com/google/uuid"
)

const (
	MaxRequest = 128 << 10
	maxText    = 16 << 10
	pageSize   = 16
)

var (
	ErrInvalid  = errors.New("invalid")
	ErrTooLarge = errors.New("too-large")
	ErrConflict = errors.New("conflict")
)

type Segment struct {
	RowID  string `json:"rowID"`
	Start  *int64 `json:"start"`
	Quote  string `json:"quote"`
	Prefix string `json:"prefix"`
	Suffix string `json:"suffix"`
}

type Anchor struct {
	Segments []Segment `json:"segments"`
}

// The first message's ID is the thread ID. Every reply or status change
// has its own ID so a dropped response can be retried safely.
type Post struct {
	ID         string   `json:"id"`
	ThreadID   string   `json:"threadID"`
	DocumentID string   `json:"documentID"`
	Anchor     *Anchor  `json:"anchor,omitzero"`
	Body       string   `json:"body,omitempty"`
	Mentions   []string `json:"mentions"`
	Resolved   *bool    `json:"resolved,omitzero"`
	TargetID   *string  `json:"targetID,omitzero"`
	Deleted    *bool    `json:"deleted,omitzero"`
}

type Event struct {
	Post
	Seq         int64     `json:"seq"`
	AuthorID    string    `json:"authorID"`
	AuthorEmail string    `json:"authorEmail"`
	CreatedAt   time.Time `json:"createdAt"`
}

type Page struct {
	Events  []Event `json:"events"`
	HasMore bool    `json:"hasMore"`
}

func validID(id string) bool {
	return len(id) == 36 && uuid.Validate(id) == nil && strings.ToUpper(id) == id
}

func validText(text string) bool {
	for _, r := range text {
		if unicode.IsControl(r) && r != '\n' && r != '\t' {
			return false
		}
	}
	return true
}

func (p Post) Validate() error {
	if !validID(p.ID) || !validID(p.ThreadID) || !validID(p.DocumentID) ||
		(p.ID == p.ThreadID) != (p.Anchor != nil) {
		return ErrInvalid
	}
	if p.TargetID != nil && (!validID(*p.TargetID) || *p.TargetID == p.ID || p.Anchor != nil || p.Resolved != nil) {
		return ErrInvalid
	}
	if p.Deleted != nil && (!*p.Deleted || p.TargetID == nil) {
		return ErrInvalid
	}
	if p.Resolved != nil || p.Deleted != nil {
		if p.Body != "" || len(p.Mentions) != 0 || p.Anchor != nil {
			return ErrInvalid
		}
		return nil
	}
	if len(p.Body) > maxText || len(p.Mentions) > 16 {
		return ErrTooLarge
	}
	// Foundation's whitespacesAndNewlines also includes the zero-width space.
	blank := func(r rune) bool { return r == '\u200b' || unicode.IsSpace(r) }
	if strings.TrimFunc(p.Body, blank) == "" || !validText(p.Body) {
		return ErrInvalid
	}
	seen := make(map[string]bool)
	for _, id := range p.Mentions {
		if !validID(id) || seen[id] {
			return ErrInvalid
		}
		seen[id] = true
	}
	if p.Anchor != nil {
		return p.Anchor.validate()
	}
	return nil
}

func (a Anchor) validate() error {
	if len(a.Segments) == 0 {
		return ErrInvalid
	}
	if len(a.Segments) > 64 {
		return ErrTooLarge
	}
	remaining := maxText
	seen := make(map[string]bool)
	for _, s := range a.Segments {
		if len(s.Quote) > remaining || len(s.Prefix) > 128 || len(s.Suffix) > 128 {
			return ErrTooLarge
		}
		if !validID(s.RowID) || seen[s.RowID] || s.Start == nil || *s.Start < 0 || *s.Start > 64<<20 ||
			s.Quote == "" || !validText(s.Quote) || !validText(s.Prefix) || !validText(s.Suffix) {
			return ErrInvalid
		}
		seen[s.RowID] = true
		remaining -= len(s.Quote)
	}
	return nil
}
