package catalog

import (
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestOrganizationUpgradePreservesGrantsAtomically(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "v2")
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	legacy, err := sql.Open("sqlite", filepath.Join(path, "catalog.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	_, err = legacy.Exec(schema + workspaceMetadata + sharing + `
        INSERT INTO users VALUES('a','sub-a','a@example.invalid',1),('b','sub-b','b@example.invalid',1);
        INSERT INTO organizations VALUES('team','팀',NULL);
        INSERT INTO memberships VALUES('a','team','admin');
        INSERT INTO workspaces VALUES('space','team','공간','a','initial');
        INSERT INTO grants VALUES('grant','space','','b','viewer');`)
	if err != nil {
		t.Fatal(err)
	}
	if err := legacy.Close(); err != nil {
		t.Fatal(err)
	}
	ctx := t.Context()
	s, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	var version int
	if err = s.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil || version != 10 {
		t.Fatal(version, err)
	}
	if owner, err := s.Workspace(ctx, "a", "space"); err != nil || !owner.CanManage || owner.Inherited {
		t.Fatal("lost administrator", owner, err)
	}
	if _, err = s.db.Exec(`CREATE TRIGGER keep_grant BEFORE DELETE ON grants
	    BEGIN SELECT RAISE(ABORT, 'blocked'); END`); err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	invite, _, err := s.CreateInvitation(ctx, "a", "team", "b@example.invalid", now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := s.AcceptInvitation(ctx, "b", invite.ID, true, now); err == nil {
		t.Fatal("failed grant replacement published membership")
	}
	if member, err := s.Workspace(ctx, "b", "space"); err != nil || member.Role != "viewer" || member.Inherited {
		t.Fatal("lost original grant", member, err)
	}
	if _, err := s.db.Exec("DROP TRIGGER keep_grant"); err != nil {
		t.Fatal(err)
	}
	if _, change, err := s.AcceptInvitation(ctx, "b", invite.ID, true, now); err != nil || len(change.Members) != 2 {
		t.Fatal("new membership rejected after migration", change, err)
	}
	if _, err := s.RemoveMember(ctx, "a", "team", "b"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Workspace(ctx, "b", "space"); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("previous grant was not superseded", err)
	}
}

func TestConcurrentOrganizationCreationAndLimits(t *testing.T) {
	ctx := t.Context()
	s, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	now := time.Now()
	owner, err := s.Login(ctx, "owner", "owner@example.invalid", "session", now, now.Add(time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	results := make(chan error, 2)
	for range 2 {
		go func() {
			_, err := s.CreateOrganization(ctx, owner, "동시")
			results <- err
		}()
	}
	first, second := <-results, <-results
	if first != nil {
		first, second = second, first
	}
	if first != nil || !errors.Is(second, ErrConflict) {
		t.Fatal("duplicate concurrent creation", first, second)
	}
	for i := range MaxOrganizations - 2 {
		if _, err := s.CreateOrganization(ctx, owner, fmt.Sprint(i)); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.CreateOrganization(ctx, owner, "한도 초과"); !errors.Is(err, ErrLimit) {
		t.Fatal("organization limit ignored", err)
	}
	actor, err := s.Login(ctx, "other", "other@example.invalid", "other-session", now, now.Add(time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	team, err := s.CreateOrganization(ctx, actor, "동시")
	if err != nil {
		t.Fatal("organization names collided across administrators", err)
	}
	invite, _, err := s.CreateInvitation(ctx, actor, team.ID, "owner@example.invalid", now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := s.AcceptInvitation(ctx, owner, invite.ID, false, now); !errors.Is(err, ErrLimit) {
		t.Fatal("invitation bypassed organization limit", err)
	}
	if err := s.DeclineInvitation(ctx, owner, invite.ID, now); err != nil {
		t.Fatal(err)
	}
	for i := range MaxMembers {
		key := fmt.Sprint(i)
		email := key + "@example.invalid"
		user, err := s.Login(ctx, key, email, key, now, now.Add(time.Hour))
		if err != nil {
			t.Fatal(err)
		}
		invite, _, err := s.CreateInvitation(ctx, actor, team.ID, email, now)
		if i == MaxMembers-1 {
			if !errors.Is(err, ErrLimit) {
				t.Fatal("member limit ignored", err)
			}
		} else if err != nil {
			t.Fatal(err)
		} else if _, _, err = s.AcceptInvitation(ctx, user, invite.ID, false, now); err != nil {
			t.Fatal(err)
		}
	}
	if members, err := s.OrganizationMembers(ctx, actor, team.ID); err != nil || len(members) != MaxMembers {
		t.Fatal("inconsistent membership limit", err, len(members))
	}
}
