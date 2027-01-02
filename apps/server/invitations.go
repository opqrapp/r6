package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"net/mail"
	"os"
	"path/filepath"
	"strings"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/invitemail"
)

const (
	sentInvitations     = "/v1/organizations/{organization}/invitations"
	receivedInvitations = "/v1/invitations"
)

// The proxy and app links belong to beta. A copied environment file alone
// must never enable delivery from a different data directory.
func (s *server) configureInvitationMail() {
	mailer, err := invitemail.New(os.Getenv("R6_EMAIL_ENDPOINT"), os.Getenv("R6_EMAIL_ACCOUNT_ID"))
	if err != nil {
		log.Print("invitation email disabled: invalid configuration")
		return
	}
	if mailer == nil {
		return
	}
	channel, err := os.ReadFile(filepath.Join(filepath.Dir(s.root), ".channel"))
	if err != nil || string(channel) != "beta" {
		log.Print("invitation email disabled: beta data required")
		return
	}
	s.sendInvitationMail = mailer.Send
}

func (s *server) registerInvitations() {
	if !s.localOnly {
		s.registerWorkspaceInvitations()
	}
	s.mux.HandleFunc("GET "+sentInvitations, s.listInvitations)
	s.mux.HandleFunc("GET "+receivedInvitations, s.listInvitations)
	s.mux.HandleFunc("POST "+sentInvitations, s.sendInvitation)
	s.mux.HandleFunc("POST "+sentInvitations+"/{invitation}/resend", s.sendInvitation)
	s.mux.HandleFunc("DELETE "+sentInvitations+"/{invitation}", s.resolveInvitation)
	s.mux.HandleFunc("DELETE "+receivedInvitations+"/{invitation}", s.resolveInvitation)
	s.mux.HandleFunc("POST "+receivedInvitations+"/{invitation}/accept", s.resolveInvitation)
}

type invitationList struct {
	Invitations          []catalog.Invitation `json:"invitations"`
	WorkspaceInvitations []catalog.Invitation `json:"workspaceInvitations,omitzero"`
}

func (s *server) listInvitations(w http.ResponseWriter, r *http.Request) {
	org := r.PathValue("organization")
	if r.URL.RawQuery != "" || r.ContentLength != 0 || (org != "" && !uuid.MatchString(org)) {
		fault(w, errInvalid)
		return
	}
	var list invitationList
	var err error
	if org == "" {
		now := time.Now()
		list.Invitations, err = s.catalog.ReceivedInvitations(r.Context(), current(r), now)
		if err == nil && !s.localOnly {
			list.WorkspaceInvitations, err = s.catalog.ReceivedWorkspaceInvitations(r.Context(), current(r), now)
		}
	} else {
		list.Invitations, err = s.catalog.OrganizationInvitations(r.Context(), current(r), org, time.Now())
	}
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (s *server) sendInvitation(w http.ResponseWriter, r *http.Request) {
	org, id := r.PathValue("organization"), r.PathValue("invitation")
	workspace := r.PathValue("workspace")
	if r.URL.RawQuery != "" || (!uuid.MatchString(org) && !uuid.MatchString(workspace)) || (id != "" && (!uuid.MatchString(id) || r.ContentLength != 0)) {
		fault(w, errInvalid)
		return
	}
	if !s.limits.accept("invite:"+current(r), 60) {
		limited(w)
		return
	}
	var in struct {
		Email    string                 `json:"email"`
		Message  string                 `json:"message"`
		Role     catalog.InvitationRole `json:"role"`
		Revision string                 `json:"revision"`
	}
	if id == "" {
		in.Role = catalog.InviteMember
		if !readRequest(w, r, &in) {
			return
		}
		if (workspace != "" && !hash.MatchString(in.Revision)) || (org != "" && in.Revision != "") {
			fault(w, errInvalid)
			return
		}
		in.Email = strings.TrimSpace(in.Email)
		address, err := mail.ParseAddress(in.Email)
		if err != nil || address.Address != in.Email || !validInvitationEmail(in.Email) {
			fault(w, errInvalid)
			return
		}
	}
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	send := true
	var invitation catalog.Invitation
	var err error
	if workspace != "" {
		_, err = s.managedPublishedWorkspace(r)
		if err == nil {
			if id == "" {
				invitation, send, err = s.catalog.CreateWorkspaceInvitation(r.Context(), current(r), workspace, in.Email, in.Message, in.Role, time.Now(), in.Revision)
			} else {
				invitation, err = s.catalog.ResendWorkspaceInvitation(r.Context(), current(r), workspace, id, time.Now())
			}
		}
	} else if id == "" {
		invitation, send, err = s.catalog.CreateInvitationWithMessage(r.Context(), current(r), org, in.Email, in.Message, in.Role, time.Now())
	} else {
		invitation, err = s.catalog.ResendInvitation(r.Context(), current(r), org, id, time.Now())
	}
	s.workspaceWrites.Unlock()
	if errors.Is(err, catalog.ErrInvalidInvitationMessage) || errors.Is(err, catalog.ErrInvalidInvitationRole) {
		fault(w, errInvalid)
		return
	}
	if err != nil {
		fault(w, err)
		return
	}
	// Delivery cannot roll back a committed invitation or block other membership changes.
	if send {
		s.deliverInvitation(r.Context(), &invitation)
	}
	writeJSON(w, http.StatusOK, invitation)
}

func (s *server) deliverInvitation(parent context.Context, invitation *catalog.Invitation) {
	base := context.WithoutCancel(parent)
	status := "disabled"
	var deliveryErr error
	if s.sendInvitationMail != nil {
		ctx, cancel := context.WithTimeout(base, 5*time.Second)
		status = "sent"
		deliveryErr = s.sendInvitationMail(ctx, *invitation)
		if deliveryErr != nil {
			status = "failed"
		}
		cancel()
	}
	var summary string
	if deliveryErr != nil {
		failure := invitemail.Diagnose(deliveryErr)
		s.reportMailFailure(failure)
		summary = failure.Summary()
	} else if s.developmentLog != nil {
		s.developmentLog.Print("mail EVENT 0 ", status)
	}
	ctx, cancel := context.WithTimeout(base, 5*time.Second)
	defer cancel()
	finish := s.catalog.FinishInvitationMail
	if invitation.WorkspaceID != "" {
		finish = s.catalog.FinishWorkspaceInvitationMail
	}
	if err := finish(ctx, invitation.ID, status); err != nil {
		s.reportMailFailure(invitemail.ErrRecord)
		if summary == "" {
			summary = invitemail.ErrRecord.Summary()
		}
	} else {
		invitation.MailStatus = status
	}
	if s.developmentLinks != nil && invitation.WorkspaceID != "" && summary != "" {
		s.developmentLinks.failures.remember(invitation.ID, summary)
	}
}

func (s *server) reportMailFailure(failure invitemail.Failure) {
	if s.developmentLog != nil {
		s.developmentLog.Print(failure.Event())
		return
	}
	log.Printf("invitation mail failure: reason=%s detail=%q", failure, failure.Summary())
}

func (s *server) resolveInvitation(w http.ResponseWriter, r *http.Request) {
	org, id := r.PathValue("organization"), r.PathValue("invitation")
	if r.URL.RawQuery != "" || !uuid.MatchString(id) || (org != "" && !uuid.MatchString(org)) {
		fault(w, errInvalid)
		return
	}
	var in struct {
		ReplaceShares *bool `json:"replaceShares"`
	}
	if r.Method == http.MethodPost {
		if !readRequest(w, r, &in) {
			return
		}
		if in.ReplaceShares == nil {
			fault(w, errInvalid)
			return
		}
	} else if r.ContentLength != 0 {
		fault(w, errInvalid)
		return
	}
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	var err error
	switch {
	case org != "":
		err = s.catalog.CancelInvitation(r.Context(), current(r), org, id)
	case in.ReplaceShares == nil:
		err = s.catalog.DeclineInvitation(r.Context(), current(r), id, time.Now())
	default:
		var change catalog.MembershipChange
		org, change, err = s.catalog.AcceptInvitation(r.Context(), current(r), id, *in.ReplaceShares, time.Now())
		if err == nil {
			s.applyMembershipChange(r.Context(), org, change)
		}
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
