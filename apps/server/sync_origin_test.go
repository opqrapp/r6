package main

import (
	"fmt"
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
	objects := newMemoryObjects()
	h.objects = objects
	assets := tab + "/assets"
	digest := checksum("abc")
	file := assets + "/" + digest
	batch := fmt.Sprintf(`[{"hash":%q,"size":3}]`, digest)
	before, err := h.countBytes(t.Context(), team.ID)
	if err != nil {
		t.Fatal(err)
	}
	payload := tabChange(70, 0, "write", "이전 조직 초안")
	for _, org := range []string{"", profile.PersonalOrganizationID} {
		expect(t, send("POST", changes, seed, org), 404)
		expect(t, send("POST", tab, payload, org), 404)
		expect(t, send("POST", prefix+"/comments", "{}", org), 404)
		expect(t, send("PUT", prefix+"/assets/"+strings.Repeat("0", 64), "", org), 404)
		expect(t, send("PUT", file, "abc", org), 404)
		expect(t, send("POST", assets, batch, org), 404)
	}
	expect(t, send("HEAD", file, "", team.ID), 404)
	if used, err := h.countBytes(t.Context(), team.ID); err != nil || used != before || len(objects.data) != 0 {
		t.Fatal("rejected upload changed storage", before, used, len(objects.data), err)
	}
	if u := h.quota.usage[team.ID]; u != nil && (u.used != before || u.pending != 0) {
		t.Fatal("rejected upload changed quota", before, u)
	}
	expect(t, send("PUT", file, "abc", team.ID), 204)
	if got := expect(t, send("POST", assets, batch, team.ID), 200); strings.TrimSpace(got) != "[]" {
		t.Fatal("uploaded asset still missing", got)
	}
	expect(t, send("GET", tab, "", team.ID), 404)
	expect(t, send("POST", changes, seed, team.ID), 200)
	expect(t, send("POST", tab, payload, team.ID), 200)
}
