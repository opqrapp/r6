package main

import (
	"net/http"
	"strings"

	"r6/server/internal/catalog"
)

// Invalid configuration disables the page without blocking ordinary logins.
func serverAdminEmails(raw string) map[string]bool {
	if len(raw) > 32768 || strings.TrimSpace(raw) == "" {
		return nil
	}
	emails := make(map[string]bool)
	for address := range strings.SplitSeq(raw, ",") {
		email := strings.ToLower(strings.TrimSpace(address))
		if !validInvitationEmail(email) || strings.ContainsAny(email, "*<>;") {
			return nil
		}
		emails[email] = true
		if len(emails) > 128 {
			return nil
		}
	}
	return emails
}

type adminPage struct {
	catalog.AdminAccounts
	MailConfigured bool `json:"mailConfigured"`
	ServerLogs     bool `json:"serverLogs"`
}

func (s *server) adminPage(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	accounts, allowed, err := s.catalog.ServerAdmin(r.Context(), current(r), true)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !allowed {
		fail(w, http.StatusForbidden, "forbidden")
		return
	}
	writeJSON(w, http.StatusOK, adminPage{
		AdminAccounts:  accounts,
		MailConfigured: s.sendInvitationMail != nil,
		ServerLogs:     s.developmentLog != nil,
	})
}
