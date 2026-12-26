package auth

import (
	"crypto/sha256"
	"sync"
	"time"
)

type InviteCode struct {
	Code      string    `json:"code"`
	ExpiresAt time.Time `json:"expiresAt"`
}

type Invitation struct {
	TeamID    string
	InviterID string
	expiresAt time.Time
	claimed   bool
}

// Only digests of outstanding codes live in memory. A claim excludes other
// joiners until the catalog transaction finishes, without blocking unrelated teams.
type Invitations struct {
	mu      sync.Mutex
	pending map[[32]byte]Invitation
}

func (i *Invitations) Issue(team, inviter string, now time.Time) (InviteCode, error) {
	i.mu.Lock()
	defer i.mu.Unlock()
	if i.pending == nil {
		i.pending = make(map[[32]byte]Invitation)
	}
	active := 0
	for key, invite := range i.pending {
		if !now.Before(invite.expiresAt) {
			delete(i.pending, key)
		} else if invite.InviterID == inviter {
			active++
		}
	}
	if active >= 16 || len(i.pending) >= 4096 {
		return InviteCode{}, ErrLimit
	}
	out := InviteCode{Code: Secret(), ExpiresAt: now.UTC().Truncate(time.Second).Add(10 * time.Minute)}
	key := sha256.Sum256([]byte(out.Code))
	i.pending[key] = Invitation{TeamID: team, InviterID: inviter, expiresAt: out.ExpiresAt}
	return out, nil
}

func (i *Invitations) Lookup(code string, claim bool, now time.Time) (Invitation, bool) {
	i.mu.Lock()
	defer i.mu.Unlock()
	key := sha256.Sum256([]byte(code))
	item, exists := i.pending[key]
	if !exists || item.claimed {
		return Invitation{}, false
	}
	if !now.Before(item.expiresAt) {
		delete(i.pending, key)
		return Invitation{}, false
	}
	if claim {
		item.claimed = true
		i.pending[key] = item
	}
	return item, true
}

func (i *Invitations) Finish(code string, joined bool) {
	i.mu.Lock()
	defer i.mu.Unlock()
	key := sha256.Sum256([]byte(code))
	if item, ok := i.pending[key]; ok && item.claimed {
		if joined {
			delete(i.pending, key)
		} else {
			item.claimed = false
			i.pending[key] = item
		}
	}
}

func (i *Invitations) RevokeTeam(team string) {
	i.mu.Lock()
	defer i.mu.Unlock()
	for key, item := range i.pending {
		if item.TeamID == team {
			delete(i.pending, key)
		}
	}
}
