package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestSyncOriginAfterManagementTransfer(t *testing.T) {
	h := serve(t, t.TempDir())
	profile := login(t, h, "a", testToken)
	team := createTeam(t, h)
	expect(t, call(h, "POST", changes, seed), 200)
	db := fixtureDB(t, h)
	// Keep the same editor on both sides of the management change.
	if _, err := db.Exec("UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec("INSERT INTO managed_moves VALUES(?)", ws); err != nil {
		t.Fatal(err)
	}
	send := func(method, path, body, org string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+testToken)
		if org != "" {
			r.Header.Set(syncOrganizationHeader, org)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	tab := tabsPath + "/" + uid(21)
	payload := tabChange(70, 0, "write", "이전 조직 초안")
	for _, org := range []string{"", profile.PersonalOrganizationID} {
		expect(t, send("POST", changes, seed, org), 404)
		expect(t, send("POST", tab, payload, org), 404)
		expect(t, send("POST", prefix+"/comments", "{}", org), 404)
		expect(t, send("PUT", prefix+"/assets/"+strings.Repeat("0", 64), "", org), 404)
	}
	expect(t, send("GET", tab, "", team.ID), 404)
	expect(t, send("POST", changes, seed, team.ID), 200)
	expect(t, send("POST", tab, payload, team.ID), 200)
}
