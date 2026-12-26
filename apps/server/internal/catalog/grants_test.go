package catalog

import (
	"crypto/sha256"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestMigratedAddressesAndGrantIdentity(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "v2")
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	legacy, err := sql.Open("sqlite", filepath.Join(path, "catalog.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	// A version 2 session contains an address but no verification indicator.
	if _, err := legacy.Exec(schema + workspaceMetadata + `
        INSERT INTO users VALUES('user-b','subject-b','old@example.invalid');
        INSERT INTO organizations VALUES('org-b','개인','user-b');
        INSERT INTO memberships VALUES('user-b','org-b','admin');
        INSERT INTO workspaces VALUES('space-b','org-b','이전','user-b','initial');
        INSERT INTO workspace_metadata VALUES('space-b','현재',0,2);`); err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	expiry := now.Add(time.Hour)
	digest := sha256.Sum256([]byte("previous-token"))
	if _, err := legacy.Exec("INSERT INTO sessions VALUES(?,'user-b',?,NULL)", digest[:], expiry.Unix()); err != nil {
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
	previous, err := s.Authenticate(ctx, "previous-token", now)
	if err != nil || previous != "user-b" {
		t.Fatal("existing session was lost", previous, err)
	}
	migrated, err := s.Workspace(ctx, previous, "space-b")
	if err != nil || migrated.Name != "현재" || migrated.Revision != 2 || migrated.Role != "owner" {
		t.Fatal("prior workspace metadata or ownership was lost", migrated, err)
	}
	owner, err := s.Login(ctx, "subject-a", "a@example.invalid", "owner-token", now, expiry)
	if err != nil {
		t.Fatal(err)
	}
	profile, err := s.Profile(ctx, owner)
	if err != nil {
		t.Fatal(err)
	}
	space, err := s.Register(ctx, owner, Registration{OrganizationID: profile.PersonalOrganizationID, Name: "초대 테스트", RequestID: "new"})
	if err != nil {
		t.Fatal(err)
	}
	member := Collaborator{Email: "old@example.invalid", Role: "viewer"}
	if _, err := s.ChangeGrant(ctx, owner, space, "", member, nil); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("unverified migrated email was used for an invitation", err)
	}
	login := func(sub, email, token string) string {
		t.Helper()
		id, err := s.Login(ctx, sub, email, token, now, expiry)
		if err != nil {
			t.Fatal(err)
		}
		return id
	}
	if user := login("subject-b", member.Email, "verified"); user != previous {
		t.Fatal("new login did not preserve account ID")
	}
	failed := errors.New("snapshot failed")
	_, err = s.ChangeGrant(ctx, owner, space, "doc", member, func(string) error { return failed })
	if !errors.Is(err, failed) {
		t.Fatal(err)
	}
	if got, err := s.Collaborators(ctx, space, "doc"); err != nil || len(got) != 1 {
		t.Fatal("a failed snapshot published a grant", got, err)
	}
	if grant, err := s.ChangeGrant(ctx, owner, space, "", member, nil); err != nil || grant.UserID != previous {
		t.Fatal(grant, err)
	}
	newUser := login("subject-c", member.Email, "duplicate")
	if _, err := s.ChangeGrant(ctx, owner, space, "", member, nil); !errors.Is(err, ErrConflict) {
		t.Fatal("ambiguous email selected a user", err)
	}
	login("subject-b", "replacement@example.invalid", "renamed")
	member.UserID = previous
	member.Role = "editor"
	if _, err := s.ChangeGrant(ctx, owner, space, "", member, nil); !errors.Is(err, ErrConflict) {
		t.Fatal("stale role update invited a different user", err)
	}
	if grant, err := s.Workspace(ctx, previous, space); err != nil || grant.Role != "viewer" {
		t.Fatal("address change invalidated a stable grant", grant, err)
	}
	if _, err := s.Workspace(ctx, newUser, space); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("an email recipient inherited another account's access")
	}
}
