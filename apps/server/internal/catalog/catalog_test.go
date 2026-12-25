package catalog

import (
	"database/sql"
	"errors"
	"testing"
	"time"
)

func TestConcurrentSignupsCreateOnePersonalOrganization(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Now()
	expires := now.Add(time.Hour)
	result := make(chan error, 2)
	for _, token := range []string{"one", "two"} {
		go func() {
			_, err := db.Login(t.Context(), "same", "old@example.invalid", token, now, expires)
			result <- err
		}()
	}
	for range 2 {
		if err := <-result; err != nil {
			t.Fatal(err)
		}
	}
	id, err := db.Login(t.Context(), "same", "new@example.invalid", "three", now, expires)
	if err != nil {
		t.Fatal(err)
	}
	profile, err := db.Profile(t.Context(), id)
	if err != nil || profile.Email != "new@example.invalid" || len(profile.Organizations) != 1 || profile.Organizations[0].Role != "admin" || profile.Organizations[0].ID != profile.PersonalOrganizationID {
		t.Fatalf("duplicate or missing organization: %+v %v", profile, err)
	}
	if err := db.Logout(t.Context(), "one", now); err != nil {
		t.Fatal(err)
	}
	for _, tt := range []struct {
		token string
		at    time.Time
		want  string
	}{{"one", now, ""}, {"two", expires, ""}, {"two", now, id}, {"three", now, id}} {
		got, err := db.Authenticate(t.Context(), tt.token, tt.at)
		if got != tt.want || (got == "" && !errors.Is(err, sql.ErrNoRows)) {
			t.Fatalf("incorrect session identity: %q %v", got, err)
		}
	}
	// A failed final session write must roll back account and organization creation.
	if _, err := db.Login(t.Context(), "another", "new@example.invalid", "two", now, expires); err == nil {
		t.Fatal("unexpected token reuse")
	}
	for _, table := range []string{"users", "organizations", "memberships"} {
		var count int
		err = db.db.QueryRow("SELECT count(*) FROM " + table).Scan(&count)
		if err != nil || count != 1 {
			t.Fatalf("unexpected %s count %d %v", table, count, err)
		}
	}
	if _, err := db.db.Exec("DELETE FROM memberships"); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Login(t.Context(), "same", "current@example.invalid", "four", now, expires); err != nil {
		t.Fatal(err)
	}
	p, err := db.Profile(t.Context(), id)
	if err != nil || len(p.Organizations) != 0 {
		t.Fatal("login restored removed membership")
	}
}
