package catalog

import (
	"errors"
	"testing"
	"time"
)

func TestTeamMembershipBounds(t *testing.T) {
	s, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	ctx := t.Context()
	now := time.Now()
	create := func(sub string) string {
		t.Helper()
		user, err := s.Login(ctx, sub, sub+"@example.invalid", sub, now, now.Add(time.Hour))
		if err != nil {
			t.Fatal(err)
		}
		return user
	}
	owner, guest := create("owner"), create("guest")
	team, err := s.CreateTeam(ctx, owner, "team", "함께")
	if err != nil {
		t.Fatal(err)
	}
	for n := 1; n < MaxOrganizations; n++ {
		id, err := newID()
		if err != nil {
			t.Fatal(err)
		}
		if _, err := s.CreateTeam(ctx, guest, id, "공동"); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.CreateTeam(ctx, guest, "excess", "초과"); !errors.Is(err, ErrLimit) {
		t.Fatalf("organization limit not enforced: %v", err)
	}
	if _, err := s.JoinTeam(ctx, guest, team.ID, owner); !errors.Is(err, ErrLimit) {
		t.Fatalf("joined too many teams: %v", err)
	}
	var count int
	if err := s.db.QueryRow("SELECT count(*) FROM organizations").Scan(&count); err != nil || count != MaxOrganizations+2 {
		t.Fatalf("failed creation left an orphan: %d, %v", count, err)
	}

	if _, err := s.db.Exec(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<?)
		INSERT INTO users(id,google_sub,email)
		SELECT printf('A0000000-0000-4000-8000-%012d',i),'member-'||i,'member-'||i||'@example.invalid' FROM n`, MaxMembers-2); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`INSERT INTO memberships(user_id,organization_id,role)
		SELECT id,?,'admin' FROM users WHERE google_sub LIKE 'member-%'`, team.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := s.JoinTeam(ctx, create("last"), team.ID, owner); err != nil {
		t.Fatal(err)
	}
	if _, err := s.JoinTeam(ctx, create("extra"), team.ID, owner); !errors.Is(err, ErrLimit) {
		t.Fatalf("team limit not enforced: %v", err)
	}
}
