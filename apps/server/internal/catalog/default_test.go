package catalog

import (
	"testing"
	"time"
)

func starterAccount(t *testing.T) (*Store, string) {
	t.Helper()
	s, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	now := time.Now()
	user, err := s.Login(t.Context(), "starter", "test@example.invalid", "token", now, now.Add(time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	return s, user
}

func TestStarterCompanyAtomicRegistration(t *testing.T) {
	s, user := starterAccount(t)
	ctx := t.Context()
	if _, err := s.db.Exec(`CREATE TRIGGER fail_company BEFORE INSERT ON workspaces
		WHEN NEW.name='회사 작업공간' BEGIN SELECT RAISE(ABORT,'blocked'); END`); err != nil {
		t.Fatal(err)
	}
	if _, _, err := s.PersonalWorkspace(ctx, user, true, nil); err == nil {
		t.Fatal("unexpected partial registration")
	}
	profile, err := s.Profile(ctx, user)
	if err != nil || len(profile.Organizations) != 1 {
		t.Fatal("company escaped rollback", profile, err)
	}
	if _, err := s.db.Exec("DROP TRIGGER fail_company"); err != nil {
		t.Fatal(err)
	}
	id, _, err := s.PersonalWorkspace(ctx, user, true, nil)
	if err != nil {
		t.Fatal(err)
	}
	company, err := s.StarterCompany(ctx, user, id)
	if err != nil || company == "" {
		t.Fatal("missing starter", err)
	}
	ws, err := s.Workspace(ctx, user, company)
	if err != nil || ws.OrganizationID == profile.PersonalOrganizationID || !ws.CanManage || ws.Name != "회사 작업공간" {
		t.Fatal(ws, err)
	}
	if _, err := s.db.Exec("UPDATE memberships SET role='member' WHERE organization_id=?", ws.OrganizationID); err != nil {
		t.Fatal(err)
	}
	if got, err := s.StarterCompany(ctx, user, id); err != nil || got != "" {
		t.Fatal("lost admin rights", got, err)
	}
	if _, err := s.db.Exec("UPDATE memberships SET role='admin' WHERE organization_id=?", ws.OrganizationID); err != nil {
		t.Fatal(err)
	}
	deleted := true
	if _, err := s.UpdateWorkspace(ctx, user, company, 0, "", &deleted, true, func(string) (bool, error) { return false, nil }); err != nil {
		t.Fatal(err)
	}
	if err := s.DeleteOrganization(ctx, user, ws.OrganizationID); err != nil {
		t.Fatal(err)
	}
	if got, _, err := s.PersonalWorkspace(ctx, user, true, nil); err != nil || got != id {
		t.Fatal(got, err)
	}
	if got, err := s.StarterCompany(ctx, user, id); err != nil || got != "" {
		t.Fatal("restored deleted company", got, err)
	}
}

func TestExistingPersonalRegistrationSkipsCompany(t *testing.T) {
	s, user := starterAccount(t)
	ctx := t.Context()
	profile, err := s.Profile(ctx, user)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = s.db.Exec("INSERT INTO workspaces VALUES('legacy',?,'내 작업 공간',?,?)",
		profile.PersonalOrganizationID, user, defaultRequest); err != nil {
		t.Fatal(err)
	}
	id, seed, err := s.PersonalWorkspace(ctx, user, false, func(string) (bool, error) { return false, nil })
	if err != nil || !seed || id != "legacy" {
		t.Fatal(id, seed, err)
	}
	if got, err := s.StarterCompany(ctx, user, id); err != nil || got != "" {
		t.Fatal("added company to legacy account", got, err)
	}
}

func TestStarterCompanyDoesNotAdoptExistingOrganization(t *testing.T) {
	s, user := starterAccount(t)
	ctx := t.Context()
	if _, err := s.CreateOrganization(ctx, user, "내 회사"); err != nil {
		t.Fatal(err)
	}
	id, _, err := s.PersonalWorkspace(ctx, user, true, nil)
	if err != nil || id == "" {
		t.Fatal(id, err)
	}
	if got, err := s.StarterCompany(ctx, user, id); err != nil || got != "" {
		t.Fatal("unexpected company registration", got, err)
	}
}

func TestCompleteLocalStarter(t *testing.T) {
	for _, tc := range []struct {
		name, original, request string
		local, recover          bool
	}{
		{"intermediate", "개인 작업공간", defaultRequest, true, true},
		{"sync", "개인 작업공간", defaultRequest, false, false},
		{"legacy", "내 작업 공간", defaultRequest, true, false},
		{"ordinary", "개인 작업공간", "ordinary", true, false},
		{"other space", "개인 작업공간", defaultRequest, true, false},
		{"other membership", "개인 작업공간", defaultRequest, true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			ctx := t.Context()
			s, user := starterAccount(t)
			profile, err := s.Profile(ctx, user)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := s.db.Exec("INSERT INTO workspaces VALUES('original',?,?,?,?)",
				profile.PersonalOrganizationID, tc.original, user, tc.request); err != nil {
				t.Fatal(err)
			}
			switch tc.name {
			case "other space":
				_, err = s.Register(ctx, user, Registration{OrganizationID: profile.PersonalOrganizationID, Name: "추가", RequestID: "extra"})
			case "other membership":
				_, err = s.CreateOrganization(ctx, user, "다른 회사")
			}
			if err != nil {
				t.Fatal(err)
			}
			var first string
			for attempt := range 2 {
				id, _, err := s.PersonalWorkspace(ctx, user, tc.local, func(string) (bool, error) { return true, nil })
				if err != nil || id != "original" {
					t.Fatal(id, err)
				}
				company, err := s.StarterCompany(ctx, user, id)
				if err != nil || (company != "") != tc.recover || (attempt > 0 && company != first) {
					t.Fatal(company, err)
				}
				first = company
			}
		})
	}
}
