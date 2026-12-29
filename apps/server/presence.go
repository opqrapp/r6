package main

import (
	"crypto/sha256"
	"errors"
	"net/http"
	"sort"
	"sync"
	"time"

	"r6/server/internal/catalog"
)

const (
	presencePattern      = "POST /v1/workspaces/{workspace}/presence"
	leavePresencePattern = "DELETE /v1/workspaces/{workspace}/presence/{client}"
	presenceLifetime     = 15 * time.Second
	maxParticipants      = 128
	maxPresence          = 4096
	maxUserWindows       = 32
)

var errPresenceFull = errors.New("too-many-participants")

// A position can refer to an edit still in flight, or to an atom another
// writer has deleted. Validate its shape without consulting the current row.
type presenceAnchor struct {
	Key        string `json:"key"`
	PreferNext *bool  `json:"preferNext"`
}

func (a *presenceAnchor) valid() bool {
	if a == nil {
		return true
	}
	// CRDTSpan.key uses a prefix, eight hex digits and a final '8'.
	if a.PreferNext == nil || len(a.Key) < 10 || len(a.Key) > 512 || a.Key[len(a.Key)-1] != '8' {
		return false
	}
	for i := range len(a.Key) {
		b := a.Key[i]
		if !(b >= '0' && b <= '9' || b >= 'a' && b <= 'f') {
			return false
		}
	}
	return true
}

type location struct {
	ClientID      string          `json:"clientID"`
	DocumentID    string          `json:"documentID"`
	RowID         string          `json:"rowID"`
	Offset        int             `json:"offset"`
	EndRowID      string          `json:"endRowID"`
	EndOffset     int             `json:"endOffset"`
	Outline       bool            `json:"outline"`
	Viewport      *string         `json:"viewport,omitempty"`
	Activity      string          `json:"activity"`
	PointerRowID  *string         `json:"pointerRowID,omitempty"`
	PointerOffset *int            `json:"pointerOffset,omitzero"`
	Anchor        *presenceAnchor `json:"anchor,omitzero"`
	EndAnchor     *presenceAnchor `json:"endAnchor,omitzero"`
	PointerAnchor *presenceAnchor `json:"pointerAnchor,omitzero"`
}

func (p location) valid() bool {
	return uuid.MatchString(p.ClientID) && uuid.MatchString(p.DocumentID) &&
		uuid.MatchString(p.RowID) && uuid.MatchString(p.EndRowID) && validID(p.Viewport) &&
		p.Offset >= 0 && p.Offset <= maxPayload && p.EndOffset >= 0 && p.EndOffset <= maxPayload &&
		(p.PointerRowID == nil) == (p.PointerOffset == nil) && validID(p.PointerRowID) &&
		(p.PointerOffset == nil || (*p.PointerOffset >= 0 && *p.PointerOffset <= maxPayload)) &&
		p.Anchor.valid() && p.EndAnchor.valid() && p.PointerAnchor.valid() &&
		(p.PointerAnchor == nil || p.PointerRowID != nil) &&
		(p.Activity == "editing" || p.Activity == "viewing" || p.Activity == "idle")
}

type participant struct {
	location
	UserID string `json:"userID"`
	Email  string `json:"email"`
	Role   string `json:"role"`
}

type presencePage struct {
	Participants    []participant            `json:"participants"`
	Viewers         []catalog.DocumentViewer `json:"viewers,omitzero"`
	Role            string                   `json:"role"`
	Inherited       bool                     `json:"inherited,omitzero"`
	Seq             int64                    `json:"seq"`
	SupportsAnchors bool                     `json:"supportsAnchors"`
}

type windowKey struct {
	source, client string
}

type activeWindow struct {
	participant
	session [32]byte
	expires time.Time
}

// Only live, authenticated windows are visible. A window occupies exactly
// one document per source workspace across all of its private aliases.
type presenceRegistry struct {
	mu      sync.Mutex
	windows map[windowKey]activeWindow
}

func (p *presenceRegistry) exchange(source, token string, here participant, now time.Time) ([]participant, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.windows == nil {
		p.windows = make(map[windowKey]activeWindow)
	}
	id := windowKey{source, here.ClientID}
	session := sha256.Sum256([]byte(token))
	var others []participant
	userWindows := 0
	for key, window := range p.windows {
		if !now.Before(window.expires) {
			delete(p.windows, key)
			continue
		}
		if id == key {
			if window.session != session {
				return nil, errConflict
			}
			continue
		}
		if window.UserID == here.UserID {
			userWindows++
		}
		if key.source == source && window.DocumentID == here.DocumentID {
			others = append(others, window.participant)
		}
	}
	_, known := p.windows[id]
	if len(others) >= maxParticipants || userWindows >= maxUserWindows || (!known && len(p.windows) >= maxPresence) {
		return nil, errPresenceFull
	}
	p.windows[id] = activeWindow{here, session, now.Add(presenceLifetime)}
	sort.Slice(others, func(i, j int) bool { return others[i].ClientID < others[j].ClientID })
	return others, nil
}

func (p *presenceRegistry) remove(source, user, document string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	for id, window := range p.windows {
		if id.source == source && (user == "" || window.UserID == user) &&
			(document == "" || window.DocumentID == document) {
			delete(p.windows, id)
		}
	}
}

func (p *presenceRegistry) logout(token string) {
	session := sha256.Sum256([]byte(token))
	p.mu.Lock()
	defer p.mu.Unlock()
	for id, window := range p.windows {
		if session == window.session {
			delete(p.windows, id)
		}
	}
}

func (s *server) exchangePresence(w http.ResponseWriter, r *http.Request) {
	var here location
	if !readRequest(w, r, &here) {
		return
	}
	view := r.Header.Get("X-R6-View")
	if r.URL.RawQuery != "" || !here.valid() || len(r.Header.Values("X-R6-View")) > 1 ||
		(view != "" && view != "open" && view != "list") {
		fault(w, errInvalid)
		return
	}
	s.workspaceWrites.RLock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.RUnlock()
		return
	}
	page, err := s.recordPresence(r, here, view)
	s.workspaceWrites.RUnlock()
	if errors.Is(err, errPresenceFull) {
		limited(w)
		return
	}
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *server) recordPresence(r *http.Request, here location, view string) (presencePage, error) {
	page := presencePage{SupportsAnchors: true}
	ws, db, err := s.openDocument(r, here.DocumentID)
	if err != nil {
		return page, err
	}
	defer db.Close()
	ctx := r.Context()
	if ws.DocumentID != "" {
		page.Seq, err = latestProjection(ctx, db, ws.ID)
	} else {
		err = db.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM events").Scan(&page.Seq)
	}
	if err != nil {
		return page, err
	}
	page.Role = ws.Role
	page.Inherited = ws.Inherited
	if ws.Role == "viewer" && here.Activity == "editing" {
		here.Activity = "viewing"
	}
	self := participant{here, current(r), ws.Email, ws.Role}
	page.Participants, err = s.presence.exchange(ws.SourceID, bearer(r), self, time.Now())
	if err == nil && view != "" {
		opened := view == "open" && here.Activity != "idle"
		page.Viewers, err = s.catalog.DocumentViewers(ctx, ws, here.DocumentID, self.UserID, opened)
	}
	return page, err
}

func (s *server) leavePresence(w http.ResponseWriter, r *http.Request) {
	client := r.PathValue("client")
	if !uuid.MatchString(client) || r.URL.RawQuery != "" || r.ContentLength > 0 {
		fault(w, errInvalid)
		return
	}
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		readFault(w, r, err)
		return
	}
	id := windowKey{ws.SourceID, client}
	session := sha256.Sum256([]byte(bearer(r)))
	s.presence.mu.Lock()
	if window, ok := s.presence.windows[id]; ok && window.session == session &&
		(ws.DocumentID == "" || window.DocumentID == ws.DocumentID) {
		delete(s.presence.windows, id)
	}
	s.presence.mu.Unlock()
	w.WriteHeader(http.StatusNoContent)
}
