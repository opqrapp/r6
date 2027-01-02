package catalog

import (
	"database/sql"
	"errors"
	"testing"
	"time"
)

func workspaceOffer(t *testing.T, role InvitationRole) (*Store, string, Invitation, time.Time) {
	t.Helper()
	s, admin, org, now := invitationFixture(t)
	ctx := t.Context()
	space, err := s.Register(ctx, admin, Registration{OrganizationID: org, Name: "공간", RequestID: "test", Access: []AccessEntry{}})
	if err != nil {
		t.Fatal(err)
	}
	access, err := s.Access(ctx, admin, space, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	access.Access = append(access.Access, AccessEntry{Email: testRecipient, Role: string(role)})
	if _, err = s.Access(ctx, admin, space, &access, true); !errors.Is(err, ErrUnregisteredEmail) {
		t.Fatal("unexpected preview result", err)
	}
	invite, created, err := s.CreateWorkspaceInvitation(ctx, admin, space, "B@example.invalid", "  참여해 주세요  ", role, now, access.Revision)
	if err != nil || !created || invite.WorkspaceID != space || invite.WorkspaceName != "공간" || invite.OrganizationID != org || invite.Role != role || invite.Message != "참여해 주세요" || invite.ReplacesShares {
		t.Fatal(invite, created, err)
	}
	return s, admin, invite, now
}

func invitationPublished(string) (bool, error) { return true, nil }

func TestWorkspaceInvitationRequiresExplicitAcceptance(t *testing.T) {
	for _, role := range []InvitationRole{InviteViewer, InviteEditor} {
		t.Run(string(role), func(t *testing.T) {
			s, admin, i, now := workspaceOffer(t, role)
			ctx := t.Context()
			b := invitationLogin(t, s, "b", testRecipient, now)
			if _, err := s.Workspace(ctx, b, i.WorkspaceID); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("login gave workspace access", err)
			}
			if got, err := s.ReceivedWorkspaceInvitations(ctx, b, now); err != nil || len(got) != 1 || got[0] != i {
				t.Fatal(got, err)
			}
			if got, err := s.ReceivedInvitations(ctx, b, now); err != nil || len(got) != 0 {
				t.Fatal(got, err)
			}
			if _, err := s.WorkspaceInvitations(ctx, b, i.WorkspaceID, now); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("recipient viewed outgoing offers", err)
			}
			if err := s.CancelWorkspaceInvitation(ctx, b, i.WorkspaceID, i.ID); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("recipient canceled outgoing offer", err)
			}
			if _, _, err := s.AcceptWorkspaceInvitation(ctx, admin, i.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("wrong account accepted", err)
			}
			if _, _, err := s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, func(string) (bool, error) { return false, nil }); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("accepted unpublished workspace", err)
			}
			if _, _, err := s.AcceptInvitation(ctx, b, i.ID, true, now); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("accepted as org", err)
			}
			space, change, err := s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished)
			if err != nil || space != i.WorkspaceID || !change.Changed || change.UserID != b || len(change.Removed) != 0 {
				t.Fatal(space, change, err)
			}
			if ws, err := s.Workspace(ctx, b, space); err != nil || ws.Role != string(role) || ws.CanManage || ws.Inherited {
				t.Fatal(ws, err)
			}
			p, err := s.Profile(ctx, b)
			if err != nil || len(p.Organizations) != 2 {
				t.Fatal(p, err)
			}
			for _, org := range p.Organizations {
				if org.ID == i.OrganizationID && org.Role != "guest" {
					t.Fatal("joined organization", org)
				}
			}
			if _, err = s.LeaveShare(ctx, b, space); err != nil {
				t.Fatal(err)
			}
			if _, _, err = s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("consumed invitation replayed", err)
			}
		})
	}
}

func TestWorkspaceInvitationDelivery(t *testing.T) {
	s, admin, i, now := workspaceOffer(t, InviteViewer)
	ctx := t.Context()
	access, err := s.Access(ctx, admin, i.WorkspaceID, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	create := func(role InvitationRole, revision string) (Invitation, bool, error) {
		return s.CreateWorkspaceInvitation(ctx, admin, i.WorkspaceID, testRecipient, "retry", role, now, revision)
	}
	if _, _, err = create(InviteViewer, "stale"); !errors.Is(err, ErrConflict) {
		t.Fatal(err)
	}
	if _, _, err = create(InviteAdmin, access.Revision); !errors.Is(err, ErrInvalidInvitationRole) {
		t.Fatal(err)
	}
	if _, _, err = create(InviteEditor, access.Revision); !errors.Is(err, ErrConflict) {
		t.Fatal(err)
	}
	if prev, created, err := create(InviteViewer, access.Revision); err != nil || created || prev != i {
		t.Fatal(prev, created, err)
	}
	if got, err := s.WorkspaceInvitations(ctx, admin, i.WorkspaceID, now.Add(2*time.Minute)); err != nil || len(got) != 1 || got[0].MailStatus != "failed" {
		t.Fatal(got, err)
	}
	b := invitationLogin(t, s, "b", testRecipient, now)
	if _, _, err = create(InviteViewer, access.Revision); !errors.Is(err, ErrConflict) {
		t.Fatal("concurrent signup", err)
	}
	next, err := s.ResendWorkspaceInvitation(ctx, admin, i.WorkspaceID, i.ID, now.Add(time.Minute))
	if err != nil || next.ID == i.ID || next.Message != i.Message || next.Role != i.Role {
		t.Fatal(next, err)
	}
	if err = s.FinishWorkspaceInvitationMail(ctx, i.ID, "failed"); err != nil {
		t.Fatal(err)
	}
	if err = s.FinishWorkspaceInvitationMail(ctx, next.ID, "sent"); err != nil {
		t.Fatal(err)
	}
	if got, err := s.ReceivedWorkspaceInvitations(ctx, b, now); err != nil || len(got) != 1 || got[0].MailStatus != "sent" {
		t.Fatal(got, err)
	}
	if err = s.CancelWorkspaceInvitation(ctx, admin, i.WorkspaceID, i.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal(err)
	}
	if _, _, err = s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal(err)
	}
	if err = s.DeclineWorkspaceInvitation(ctx, b, next.ID, now); err != nil {
		t.Fatal(err)
	}
	if _, _, err = s.AcceptWorkspaceInvitation(ctx, b, next.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal(err)
	}
}

func TestWorkspaceInvitationCannotBeReassigned(t *testing.T) {
	s, admin, i, now := workspaceOffer(t, InviteEditor)
	ctx := t.Context()
	b := invitationLogin(t, s, "b", testRecipient, now)
	c := invitationLogin(t, s, "c", testRecipient, now)
	hidden := func(user string) {
		t.Helper()
		if got, err := s.ReceivedWorkspaceInvitations(ctx, user, now); err != nil || len(got) != 0 {
			t.Fatal(got, err)
		}
		if _, _, err := s.AcceptWorkspaceInvitation(ctx, user, i.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
			t.Fatal("accepted stale invitation", err)
		}
	}
	hidden(b)
	hidden(c)
	if _, err := s.ResendWorkspaceInvitation(ctx, admin, i.WorkspaceID, i.ID, now); !errors.Is(err, ErrConflict) {
		t.Fatal(err)
	}
	invitationLogin(t, s, "b", "other@example.invalid", now)
	hidden(c)
	invitationLogin(t, s, "c", "", now)
	invitationLogin(t, s, "b", testRecipient, now)
	hidden(b)
}

func TestWorkspaceInvitationInvalidation(t *testing.T) {
	for _, action := range []string{"cancel", "expired", "demote", "transfer", "archive", "block", "workspace", "team", "promotion", "legacy", "teamJoin", "membership"} {
		t.Run(action, func(t *testing.T) {
			s, admin, i, now := workspaceOffer(t, InviteEditor)
			ctx := t.Context()
			b := invitationLogin(t, s, "b", testRecipient, now)
			exec := func(query string, args ...any) {
				t.Helper()
				if _, err := s.db.Exec(query, args...); err != nil {
					t.Fatal(err)
				}
			}
			space, org := i.WorkspaceID, i.OrganizationID
			switch action {
			case "cancel":
				if err := s.CancelWorkspaceInvitation(ctx, admin, space, i.ID); err != nil {
					t.Fatal(err)
				}
			case "expired":
				now = now.Add(invitationLifetime)
				if _, err := s.ResendWorkspaceInvitation(ctx, admin, space, i.ID, now); !errors.Is(err, sql.ErrNoRows) {
					t.Fatal(err)
				}
			case "demote":
				exec("UPDATE memberships SET role='member' WHERE organization_id=?", org)
				exec("UPDATE memberships SET role='admin' WHERE organization_id=?", org)
			case "transfer":
				exec("UPDATE workspaces SET organization_id=(SELECT id FROM organizations WHERE personal_for_user_id=?) WHERE id=?", admin, space)
				exec("UPDATE workspaces SET organization_id=? WHERE id=?", org, space)
			case "archive":
				exec("INSERT INTO workspace_metadata VALUES(?,'공간',1,1)", space)
				exec("UPDATE workspace_metadata SET deleted=0 WHERE workspace_id=?", space)
			case "block":
				exec("INSERT INTO organization_blocks VALUES(?,?)", org, b)
				exec("DELETE FROM organization_blocks WHERE user_id=?", b)
			case "workspace":
				exec("INSERT INTO grants VALUES('existing',?,'',?,'viewer')", space, b)
				if _, _, err := s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
					t.Fatal(err)
				}
				var role string
				if err := s.db.QueryRow("SELECT role FROM grants WHERE id='existing'").Scan(&role); err != nil || role != "viewer" {
					t.Fatal("changed existing grant", role, err)
				}
				exec("DELETE FROM grants WHERE id='existing'")
			case "team":
				team, err := s.CreateOrganization(ctx, b, "다른 팀")
				if err != nil {
					t.Fatal(err)
				}
				exec("INSERT INTO organization_grants VALUES(?,?,'viewer')", space, team.ID)
				exec("DELETE FROM organization_grants WHERE workspace_id=?", space)
			case "promotion":
				exec("INSERT INTO memberships VALUES(?,?,'member')", b, org)
				exec("UPDATE memberships SET role='admin' WHERE user_id=? AND organization_id=?", b, org)
				exec("UPDATE memberships SET role='member' WHERE user_id=? AND organization_id=?", b, org)
			case "legacy":
				exec("DELETE FROM workspace_access WHERE workspace_id=?", space)
				exec("INSERT INTO memberships VALUES(?,?,'member')", b, org)
				exec("INSERT INTO workspace_access VALUES(?,'test')", space)
			case "teamJoin":
				exec("INSERT INTO organization_grants VALUES(?,?,'viewer')", space, org)
				exec("INSERT INTO memberships VALUES(?,?,'member')", b, org)
				exec("DELETE FROM organization_grants WHERE workspace_id=?", space)
			case "membership":
				exec("INSERT INTO memberships VALUES(?,?,'member')", b, org)
				exec("DELETE FROM memberships WHERE user_id=? AND organization_id=?", b, org)
			}
			if got, err := s.WorkspaceInvitations(ctx, admin, space, now); err != nil || len(got) != 0 {
				t.Fatal("revived invitation", got, err)
			}
			if _, _, err := s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal(err)
			}
		})
	}
}

func TestWorkspaceInvitationCannotBeBypassed(t *testing.T) {
	for _, action := range []string{"accept", "cancel", "decline", "expire"} {
		t.Run(action, func(t *testing.T) {
			s, admin, i, now := workspaceOffer(t, InviteViewer)
			ctx := t.Context()
			b := invitationLogin(t, s, "b", testRecipient, now)
			space := i.WorkspaceID
			member := Collaborator{Email: testRecipient, Role: "editor"}
			var alias string
			if _, err := s.ChangeGrant(ctx, admin, space, "doc", member, func(id string) error { alias = id; return nil }); err != nil {
				t.Fatal(err)
			}
			update, err := s.Access(ctx, admin, space, nil, false)
			if err != nil {
				t.Fatal(err)
			}
			update.Access = append(update.Access, AccessEntry{Email: testRecipient, Role: "editor"})
			if _, err = s.Access(ctx, admin, space, &update, true); !errors.Is(err, ErrConflict) {
				t.Fatal("preview bypassed", err)
			}
			update.Preview = "not-authorized"
			if _, err = s.Access(ctx, admin, space, &update, false); !errors.Is(err, ErrConflict) {
				t.Fatal("commit bypassed", err)
			}
			if _, err = s.ChangeGrant(ctx, admin, space, "", member, nil); !errors.Is(err, ErrConflict) {
				t.Fatal("direct grant bypassed", err)
			}
			if _, err = s.Workspace(ctx, b, space); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("access before acceptance", err)
			}
			switch action {
			case "accept":
				if _, _, err = s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished); err != nil {
					t.Fatal(err)
				}
				if ws, err := s.Workspace(ctx, b, alias); err != nil || ws.Role != "editor" || ws.DocumentID != "doc" {
					t.Fatal("lost existing document", ws, err)
				}
				return
			case "cancel":
				err = s.CancelWorkspaceInvitation(ctx, admin, space, i.ID)
			case "decline":
				err = s.DeclineWorkspaceInvitation(ctx, b, i.ID, now)
			case "expire":
				_, err = s.db.Exec("UPDATE workspace_invitations SET created_at=1,expires_at=2 WHERE id=?", i.ID)
			}
			if err != nil {
				t.Fatal(err)
			}
			update.Preview = ""
			preview, err := s.Access(ctx, admin, space, &update, true)
			if err != nil {
				t.Fatal(err)
			}
			update.Preview = preview.Preview
			if _, err = s.Access(ctx, admin, space, &update, false); err != nil {
				t.Fatal(err)
			}
			if ws, err := s.Workspace(ctx, b, space); err != nil || ws.Role != "editor" {
				t.Fatal(ws, err)
			}
		})
	}
}

func TestWorkspaceInvitationIndependentOfOrganizationInvitation(t *testing.T) {
	for _, first := range []string{"organization", "workspace"} {
		t.Run(first, func(t *testing.T) {
			s, admin, i, now := workspaceOffer(t, InviteViewer)
			ctx := t.Context()
			team, _, err := s.CreateInvitation(ctx, admin, i.OrganizationID, i.Email, now)
			if err != nil {
				t.Fatal(err)
			}
			b := invitationLogin(t, s, "b", i.Email, now)
			join := func() {
				t.Helper()
				if _, _, err := s.AcceptInvitation(ctx, b, team.ID, false, now); err != nil {
					t.Fatal(err)
				}
			}
			if first == "organization" {
				join()
				invitationLogin(t, s, "b", i.Email, now)
			}
			if _, err := s.Workspace(ctx, b, i.WorkspaceID); !errors.Is(err, sql.ErrNoRows) {
				t.Fatal("access before workspace acceptance", err)
			}
			if got, err := s.ReceivedWorkspaceInvitations(ctx, b, now); err != nil || len(got) != 1 || got[0] != i {
				t.Fatal(got, err)
			}
			if _, _, err := s.AcceptWorkspaceInvitation(ctx, b, i.ID, now, invitationPublished); err != nil {
				t.Fatal(err)
			}
			if first == "workspace" {
				join()
			}
			if ws, err := s.Workspace(ctx, b, i.WorkspaceID); err != nil || ws.Role != "viewer" || ws.Inherited {
				t.Fatal(ws, err)
			}
		})
	}
}
