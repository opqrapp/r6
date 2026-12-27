package catalog

import (
	"database/sql"
	"errors"
	"fmt"
	"testing"
	"time"
)

const testRecipient = "b@example.invalid"

func invitationFixture(t *testing.T) (*Store, string, string, time.Time) {
	t.Helper()
	s, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	now := time.Now().Truncate(time.Second)
	owner := invitationLogin(t, s, "admin", "a@example.invalid", now)
	team, err := s.CreateOrganization(t.Context(), owner, "팀")
	if err != nil {
		t.Fatal(err)
	}
	return s, owner, team.ID, now
}

func invitationLogin(t *testing.T, s *Store, sub, email string, now time.Time) string {
	t.Helper()
	token, err := newID()
	if err != nil {
		t.Fatal(err)
	}
	user, err := s.Login(t.Context(), sub, email, token, now, now.Add(time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	return user
}

func TestInvitationRemainsBoundToFirstVerifiedAccount(t *testing.T) {
	for _, beforeSignup := range []bool{false, true} {
		t.Run(fmt.Sprintf("beforeSignup=%v", beforeSignup), func(t *testing.T) {
			s, admin, org, now := invitationFixture(t)
			ctx := t.Context()
			if !beforeSignup {
				invitationLogin(t, s, "b", testRecipient, now)
			}
			i, created, err := s.CreateInvitation(ctx, admin, org, "B@EXAMPLE.invalid", now)
			if err != nil || !created {
				t.Fatal(i, created, err)
			}
			b := invitationLogin(t, s, "b", testRecipient, now)
			if got, err := s.ReceivedInvitations(ctx, b, now); err != nil || len(got) != 1 || got[0] != i {
				t.Fatal("first verified account did not see the invitation", got, err)
			}
			if p, err := s.Profile(ctx, b); err != nil || len(p.Organizations) != 1 {
				t.Fatal("login enrolled a member", p, err)
			}
			c := invitationLogin(t, s, "c", testRecipient, now)
			assertHidden := func(user string) {
				t.Helper()
				if got, err := s.ReceivedInvitations(ctx, user, now); err != nil || len(got) != 0 {
					t.Fatal("unexpected invitation", got, err)
				}
				if _, _, err := s.AcceptInvitation(ctx, user, i.ID, true, now); !errors.Is(err, sql.ErrNoRows) {
					t.Fatal("accepted invitation for the wrong account", err)
				}
				if err := s.DeclineInvitation(ctx, user, i.ID, now); !errors.Is(err, sql.ErrNoRows) {
					t.Fatal("declined invitation for the wrong account", err)
				}
			}
			assertHidden(b)
			assertHidden(c)
			if _, _, err := s.CreateInvitation(ctx, admin, org, testRecipient, now); !errors.Is(err, ErrConflict) {
				t.Fatal("ambiguous email was accepted", err)
			}
			invitationLogin(t, s, "b", "", now)
			assertHidden(b)
			assertHidden(c)
			if _, err := s.ResendInvitation(ctx, admin, org, i.ID, now); !errors.Is(err, ErrConflict) {
				t.Fatal("resend reassigned an invitation", err)
			}
			invitationLogin(t, s, "c", "moved@example.invalid", now)
			invitationLogin(t, s, "b", testRecipient, now)
			if err := s.DeclineInvitation(ctx, b, i.ID, now); err != nil {
				t.Fatal("original account could not decline", err)
			}
		})
	}
}

func TestInvitationSharesRecheckedAndConsentRequired(t *testing.T) {
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	b := invitationLogin(t, s, "b", testRecipient, now)
	i, _, err := s.CreateInvitation(ctx, admin, org, testRecipient, now)
	if err != nil {
		t.Fatal(err)
	}
	space, err := s.Register(ctx, admin, Registration{OrganizationID: org, Name: "테스트", RequestID: "request"})
	if err != nil {
		t.Fatal(err)
	}
	var alias string
	_, err = s.ChangeGrant(ctx, admin, space, "doc", Collaborator{Email: testRecipient, Role: "viewer"}, func(id string) error {
		alias = id
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if got, err := s.OrganizationInvitations(ctx, admin, org, now); err != nil || len(got) != 1 || got[0].ReplacesShares {
		t.Fatal("administrative list exposed the guest's shares", got, err)
	}
	if got, err := s.ReceivedInvitations(ctx, b, now); err != nil || len(got) != 1 || !got[0].ReplacesShares {
		t.Fatal("missing share warning", got, err)
	}
	if _, _, err := s.AcceptInvitation(ctx, b, i.ID, false, now); !errors.Is(err, ErrConflict) {
		t.Fatal("stale acceptance replaced a new share", err)
	}
	if w, err := s.Workspace(ctx, b, alias); err != nil || w.Role != "viewer" || w.Inherited {
		t.Fatal("lost direct share", w, err)
	}
	joined, change, err := s.AcceptInvitation(ctx, b, i.ID, true, now)
	if err != nil || joined != org || change.UserID != b || len(change.Workspaces[space]) != 1 || change.Workspaces[space][0] != alias {
		t.Fatal("failed to retire document alias", joined, change, err)
	}
	if _, err := s.Workspace(ctx, b, alias); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("obsolete alias remained accessible", err)
	}
}

func TestInvitationExpirationAndOrganizationDeletion(t *testing.T) {
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	b := invitationLogin(t, s, "b", testRecipient, now)
	i, _, err := s.CreateInvitation(ctx, admin, org, testRecipient, now)
	expiry := now.Add(7 * 24 * time.Hour)
	if err != nil || i.ExpiresAt != expiry.Unix() {
		t.Fatal(i, err)
	}
	if got, err := s.ReceivedInvitations(ctx, b, expiry.Add(-time.Second)); err != nil || len(got) != 1 || got[0].MailStatus != "failed" {
		t.Fatal("stalled mail did not become retryable", got, err)
	}
	if got, err := s.OrganizationInvitations(ctx, admin, org, expiry); err != nil || len(got) != 0 {
		t.Fatal("expired invitation listed", got, err)
	}
	if _, _, err := s.AcceptInvitation(ctx, b, i.ID, false, expiry); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("accepted expired invitation", err)
	}
	if _, err := s.ResendInvitation(ctx, admin, org, i.ID, expiry); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("revived expired invitation", err)
	}
	replacement, created, err := s.CreateInvitation(ctx, admin, org, testRecipient, expiry)
	if err != nil || !created || replacement.ID == i.ID {
		t.Fatal(replacement, err)
	}
	if err := s.DeleteOrganization(ctx, admin, org); err != nil {
		t.Fatal(err)
	}
	if got, err := s.ReceivedInvitations(ctx, b, expiry); err != nil || len(got) != 0 {
		t.Fatal("deleted organization's invite still visible", got, err)
	}
	var count int
	if err := s.db.QueryRow("SELECT count(*) FROM organization_invitations").Scan(&count); err != nil || count != 0 {
		t.Fatal("orphaned invitations", count, err)
	}
}

func TestSimultaneousInvitationRequests(t *testing.T) {
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	b := invitationLogin(t, s, "b", testRecipient, now)
	type result struct {
		item    Invitation
		created bool
		err     error
	}
	results := make(chan result, 2)
	for _, address := range []string{testRecipient, "B@EXAMPLE.invalid"} {
		go func() {
			i, created, err := s.CreateInvitation(ctx, admin, org, address, now)
			results <- result{i, created, err}
		}()
	}
	first, second := <-results, <-results
	if first.err != nil || second.err != nil || first.created == second.created || first.item != second.item {
		t.Fatal("duplicate request started multiple deliveries", first, second)
	}
	id := first.item.ID
	for range 2 {
		go func() {
			i, err := s.ResendInvitation(ctx, admin, org, id, now)
			results <- result{item: i, err: err}
		}()
	}
	sent, stale := <-results, <-results
	if sent.err != nil {
		sent, stale = stale, sent
	}
	if sent.err != nil || !errors.Is(stale.err, sql.ErrNoRows) || sent.item.ID == id {
		t.Fatal("multiple resends committed", sent, stale)
	}
	if err := s.FinishInvitationMail(ctx, id, "failed"); err != nil {
		t.Fatal(err)
	}
	if err := s.FinishInvitationMail(ctx, sent.item.ID, "sent"); err != nil {
		t.Fatal(err)
	}
	if err := s.FinishInvitationMail(ctx, sent.item.ID, "disabled"); err != nil {
		t.Fatal(err)
	}
	if got, err := s.OrganizationInvitations(ctx, admin, org, now); err != nil || len(got) != 1 || got[0].MailStatus != "sent" {
		t.Fatal("late delivery changed new invitation", got, err)
	}
	if err := s.CancelInvitation(ctx, admin, org, id); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("stale cancellation affected a new invitation", err)
	}
	for range 2 {
		go func() {
			_, _, err := s.AcceptInvitation(ctx, b, sent.item.ID, false, now)
			results <- result{err: err}
		}()
	}
	joined, missing := <-results, <-results
	if joined.err != nil {
		joined, missing = missing, joined
	}
	if joined.err != nil || !errors.Is(missing.err, sql.ErrNoRows) {
		t.Fatal("multiple acceptances committed", joined, missing)
	}
}

func TestEarlierAddressesCannotRestoreMembership(t *testing.T) {
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	user := invitationLogin(t, s, "b", testRecipient, now)
	old, _, err := s.CreateInvitation(ctx, admin, org, testRecipient, now)
	if err != nil {
		t.Fatal(err)
	}
	const changed = "different@example.invalid"
	invitationLogin(t, s, "b", changed, now)
	current, _, err := s.CreateInvitation(ctx, admin, org, changed, now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err = s.AcceptInvitation(ctx, user, current.ID, false, now); err != nil {
		t.Fatal(err)
	}
	const another = "new@example.invalid"
	other, _, err := s.CreateInvitation(ctx, admin, org, another, now)
	if err != nil {
		t.Fatal(err)
	}
	invitationLogin(t, s, "b", another, now)
	if pending, err := s.OrganizationInvitations(ctx, admin, org, now); err != nil || len(pending) != 0 {
		t.Fatal("member retained another invite", pending, err)
	}
	if _, err = s.RemoveMember(ctx, admin, org, user); err != nil {
		t.Fatal(err)
	}
	for _, i := range []Invitation{old, other} {
		invitationLogin(t, s, "b", i.Email, now)
		if _, _, err = s.AcceptInvitation(ctx, user, i.ID, false, now); !errors.Is(err, sql.ErrNoRows) {
			t.Fatal("earlier address restored removed membership", i, err)
		}
	}
}

func TestPendingInvitationsReserveSeatsUntilExpiry(t *testing.T) {
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	for n := range MaxMembers - 1 {
		if _, created, err := s.CreateInvitation(ctx, admin, org, fmt.Sprintf("u%d@example.invalid", n), now); err != nil || !created {
			t.Fatal("valid invitation rejected", n, err)
		}
	}
	if _, _, err := s.CreateInvitation(ctx, admin, org, testRecipient, now); !errors.Is(err, ErrLimit) {
		t.Fatal("pending invite limit ignored", err)
	}
	if _, created, err := s.CreateInvitation(ctx, admin, org, "U0@example.invalid", now); err != nil || created {
		t.Fatal("retry consumed another seat", err)
	}
	if _, created, err := s.CreateInvitation(ctx, admin, org, testRecipient, now.Add(invitationLifetime)); err != nil || !created {
		t.Fatal("expired invitations retained seats", err)
	}
}
