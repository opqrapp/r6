package main

import (
	"context"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestCanceledCatalogReads(t *testing.T) {
	h := serve(t, t.TempDir())
	user := login(t, h, "a", testToken)
	ctx, cancel := context.WithCancel(withUser(t.Context(), user.UserID))
	cancel()
	for _, route := range []struct{ method, path string }{
		{"GET", "/v1/me?sharing=1"},
		{"GET", organizationsPath + "/" + user.PersonalOrganizationID + "/members"},
		{"GET", "/v1/workspaces"},
		{"GET", prefix},
		{"GET", prefix + "/entries"},
		{"GET", prefix + "/search-text"},
		{"GET", prefix + "/members"},
		{"GET", prefix + "/collaborators"},
		{"GET", prefix + "/documents/" + uid(2) + "/collaborators"},
		{"GET", prefix + "/assets/" + strings.Repeat("a", 64)},
		{"DELETE", prefix + "/presence/" + uid(3)},
	} {
		// Exercise both the initial account check and the query after routing.
		for _, routed := range []bool{false, true} {
			r := httptest.NewRequestWithContext(ctx, route.method, route.path, nil)
			r.Header.Set("Authorization", "Bearer "+testToken)
			w := httptest.NewRecorder()
			if routed {
				h.mux.ServeHTTP(w, r)
			} else {
				h.ServeHTTP(w, r)
			}
			if w.Body.Len() != 0 || w.Header().Get("Content-Type") != "" {
				t.Errorf("%s %s after routing=%v returned %d after cancellation",
					route.method, route.path, routed, w.Code)
			}
		}
	}
}
