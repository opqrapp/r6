// Package comments keeps selection discussions independent of document revisions.
package comments

import (
	"errors"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf16"
	"unicode/utf8"

	"github.com/google/uuid"
)

const (
	MaxRequest   = 128 << 10
	maxText      = 16 << 10
	contextBytes = 128
	pageSize     = 16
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
	Segments         []Segment `json:"segments"`
	WithoutSelection bool      `json:"withoutSelection,omitzero"`
	// Keep the display label nonempty so older readers can decode this event.
	EmptyRow bool `json:"emptyRow,omitzero"`
	// UTF-16 start and length of the picked @token within the quoted row.
	RowMention *[2]int `json:"rowMention,omitzero"`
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
	// Each picked occurrence is [UTF-16 start, UTF-16 length, index in Mentions].
	MentionRanges  [][3]int          `json:"mentionRanges,omitempty"`
	AgentRevisions map[string]string `json:"agentRevisions,omitempty"`
	Assignment     bool              `json:"assignment,omitzero"`
	// Only clients that can review an exact proposal opt in to editing tools.
	AgentEdits bool `json:"agentEdits,omitzero"`
	// Set by the server only for generated replies.
	IsAgent bool `json:"isAgent,omitzero"`
}

type Event struct {
	Post
	Seq         int64     `json:"seq"`
	AuthorID    string    `json:"authorID"`
	AuthorEmail string    `json:"authorEmail"`
	CreatedAt   time.Time `json:"createdAt"`
}

type Page struct {
	Events                []Event `json:"events"`
	HasMore               bool    `json:"hasMore"`
	SupportsAgents        bool    `json:"supportsAgents"`
	SupportsAgentEdits    bool    `json:"supportsAgentEdits"`
	SupportsMentionRanges bool    `json:"supportsMentionRanges"`
	SupportsAssignments   bool    `json:"supportsAssignments"`
	SupportsRowMentions   bool    `json:"supportsRowMentions"`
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

// Foundation's whitespacesAndNewlines also includes the zero-width space.
func commentSpace(r rune) bool { return r == '\u200b' || unicode.IsSpace(r) }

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
	if len(p.Mentions) > 16 {
		return ErrTooLarge
	}
	if p.Assignment && (p.Anchor == nil || p.Anchor.EmptyRow || len(p.Anchor.Segments) != 1 ||
		strings.TrimFunc(p.Anchor.Segments[0].Quote, commentSpace) == "" ||
		len(p.Mentions) != 1 || p.IsAgent || len(p.AgentRevisions) != 0) {
		return ErrInvalid
	}
	if p.AgentEdits && (p.IsAgent || p.TargetID != nil || len(p.AgentRevisions) == 0) {
		return ErrInvalid
	}
	if len(p.AgentRevisions) > len(p.Mentions) ||
		(len(p.AgentRevisions) > 0 && len(p.MentionRanges) == 0 && p.TargetID == nil) {
		return ErrInvalid
	}
	for id, revision := range p.AgentRevisions {
		if !validID(revision) || !slices.Contains(p.Mentions, id) {
			return ErrInvalid
		}
	}
	if p.Resolved != nil || p.Deleted != nil {
		if p.Body != "" || len(p.Mentions) != 0 || len(p.MentionRanges) != 0 || p.Anchor != nil {
			return ErrInvalid
		}
		return nil
	}
	if len(p.Body) > maxText {
		return ErrTooLarge
	}
	if strings.TrimFunc(p.Body, commentSpace) == "" || !validText(p.Body) {
		return ErrInvalid
	}
	seen := make(map[string]bool)
	for _, id := range p.Mentions {
		if !validID(id) || seen[id] {
			return ErrInvalid
		}
		seen[id] = true
	}
	if len(p.MentionRanges) != 0 && !p.validMentionRanges() {
		return ErrInvalid
	}
	if p.Anchor != nil {
		if err := p.Anchor.validate(); err != nil {
			return err
		}
		if p.Anchor.RowMention != nil && !p.validRowMention() {
			return ErrInvalid
		}
	}
	return nil
}

func validMentionToken(text []uint16, start, length int) bool {
	if start < 0 || length < 2 || length > 513 || start > len(text)-length || text[start] != '@' {
		return false
	}
	end := start + length
	// The opening @ is a scalar boundary. Do not end inside a surrogate pair.
	if end < len(text) && utf16.DecodeRune(rune(text[end-1]), rune(text[end])) != unicode.ReplacementChar {
		return false
	}
	for _, unit := range text[start:end] {
		if commentSpace(rune(unit)) {
			return false
		}
	}
	return true
}

// A row mention identifies one occurrence in the editor and the matching
// recipient in the first comment. Keep the entire row as the model's quote.
func (p Post) validRowMention() bool {
	a := p.Anchor
	if len(a.Segments) != 1 || a.EmptyRow || a.WithoutSelection || p.IsAgent ||
		len(p.Mentions) != 1 || len(p.MentionRanges) != 1 || (!p.Assignment && len(p.AgentRevisions) != 1) {
		return false
	}
	row := a.Segments[0]
	start, length := a.RowMention[0], a.RowMention[1]
	if row.Start == nil || *row.Start != 0 || row.Prefix != "" || row.Suffix != "" ||
		p.MentionRanges[0] != [3]int{0, length, 0} {
		return false
	}
	text := utf16.Encode([]rune(row.Quote))
	if !validMentionToken(text, start, length) {
		return false
	}
	// CommentSegment.capture requires complete characters, including combining marks.
	offset := len(string(utf16.Decode(text[:start])))
	token := string(utf16.Decode(text[start : start+length]))
	if !wholeGraphemes(row.Quote, offset, offset+1, offset+len(token)) {
		return false
	}
	rest, found := strings.CutPrefix(p.Body, token)
	next, _ := utf8.DecodeRuneInString(rest)
	return found && (rest == "" || commentSpace(next))
}

func (p Post) validMentionRanges() bool {
	text := utf16.Encode([]rune(p.Body))
	used := make([]bool, len(p.Mentions))
	end := 0
	for _, span := range p.MentionRanges {
		start, length, index := span[0], span[1], span[2]
		if start < end || index < 0 || index >= len(used) || !validMentionToken(text, start, length) {
			return false
		}
		end = start + length
		used[index] = true
	}
	return !slices.Contains(used, false)
}

func (a Anchor) validate() error {
	if len(a.Segments) == 0 {
		return ErrInvalid
	}
	if len(a.Segments) > 64 {
		return ErrTooLarge
	}
	if a.EmptyRow {
		first := a.Segments[0]
		if !a.WithoutSelection || len(a.Segments) != 1 || first.Start == nil || *first.Start != 0 ||
			first.Quote != "빈 행" || first.Prefix != "" || first.Suffix != "" {
			return ErrInvalid
		}
	}
	remaining := maxText
	seen := make(map[string]bool)
	for _, s := range a.Segments {
		if len(s.Quote) > remaining || len(s.Prefix) > contextBytes || len(s.Suffix) > contextBytes {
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
