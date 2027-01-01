package catalog

import (
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestInvitationMessageValidation(t *testing.T) {
	limit := strings.Repeat("가💬", 120)
	for _, tc := range []struct{ input, want string }{
		{" \r\n\u3000\n", ""},
		{"\u3000여기서 함께해요.\r\n\r\n수요일에 만나요!  ", "여기서 함께해요.\n\n수요일에 만나요!"},
		{"\n" + limit + "  ", limit},
		{"👩‍💻", "👩‍💻"},
	} {
		if got, err := NormalizeInvitationMessage(tc.input); err != nil || got != tc.want {
			t.Errorf("unexpected message %q, want %q (%v)", got, tc.want, err)
		}
	}
	s, admin, org, now := invitationFixture(t)
	for _, input := range []string{limit + "a", strings.Repeat("👩‍💻", 81), "\x00", "\t", "abc\r", "\u0085", "\xff"} {
		_, created, err := s.CreateInvitationWithMessage(t.Context(), admin, org, testRecipient, input, InviteMember, now)
		if created || !errors.Is(err, ErrInvalidInvitationMessage) {
			t.Errorf("accepted invalid invitation message %q (%v)", input, err)
		}
	}
	if got, err := s.OrganizationInvitations(t.Context(), admin, org, now); err != nil || len(got) != 0 {
		t.Fatal("invalid message published invitation", got, err)
	}
}

func TestInvitationMessageSurvivesRetryAndResend(t *testing.T) {
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	const message = "개발팀에 오신 걸 환영합니다!\n같이 일해요 💬"
	first, created, err := s.CreateInvitationWithMessage(ctx, admin, org, testRecipient, " "+strings.ReplaceAll(message, "\n", "\r\n")+" ", InviteMember, now)
	if err != nil || !created || first.Message != message {
		t.Fatal(first, created, err)
	}
	retry, created, err := s.CreateInvitationWithMessage(ctx, admin, org, "B@example.invalid", "다른 내용", InviteMember, now.Add(time.Minute))
	if err != nil || created || retry != first {
		t.Fatal("retry replaced original message", retry, created, err)
	}
	user := invitationLogin(t, s, "b", testRecipient, now)
	next, err := s.ResendInvitation(ctx, admin, org, first.ID, now.Add(time.Hour))
	if err != nil || next.ID == first.ID || next.Message != message {
		t.Fatal("resend lost message", next, err)
	}
	if got, err := s.ReceivedInvitations(ctx, user, now.Add(time.Hour)); err != nil || len(got) != 1 || got[0] != next {
		t.Fatal("recipient saw different message", got, err)
	}
	if got, err := s.OrganizationInvitations(ctx, admin, org, now.Add(time.Hour)); err != nil || len(got) != 1 || got[0] != next {
		t.Fatal("admin saw different message", got, err)
	}
	if err := s.CancelInvitation(ctx, admin, org, next.ID); err != nil {
		t.Fatal(err)
	}
	clean, created, err := s.CreateInvitation(ctx, admin, org, testRecipient, now.Add(time.Hour))
	if err != nil || !created || clean.Message != "" {
		t.Fatal("replacement copied cancelled message", clean, err)
	}
}

func TestInvitationMessageUpgradePreservesV6Invitation(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "v2")
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	legacy, err := sql.Open("sqlite", filepath.Join(path, "catalog.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	_, err = legacy.Exec(schema + workspaceMetadata + sharing + organizations + agentsSchema + invitationsSchema + `
        INSERT INTO users VALUES('a','sub-a','a@example.invalid',1),('b','sub-b','b@example.invalid',1);
        INSERT INTO organizations VALUES('org','팀',NULL);
        INSERT INTO memberships VALUES('a','org','admin');
        INSERT INTO organization_invitations VALUES('i','org','a','b','b@example.invalid',1,604801,'sent');`)
	if err != nil {
		t.Fatal(err)
	}
	if err = legacy.Close(); err != nil {
		t.Fatal(err)
	}
	s, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	ctx := t.Context()
	now := time.Unix(1234, 0)
	got, err := s.ReceivedInvitations(ctx, "b", now)
	if err != nil || len(got) != 1 || got[0].ID != "i" || got[0].Role != InviteMember || got[0].Message != "" || got[0].MailStatus != "sent" {
		t.Fatal("migration changed existing invitation", got, err)
	}
	if _, _, err := s.AcceptInvitation(ctx, "b", "i", false, now); err != nil {
		t.Fatal("could not accept migrated invitation", err)
	}
}
