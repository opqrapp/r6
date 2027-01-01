package main

import (
	"encoding/json/v2"
	"fmt"
	"r6/server/internal/catalog"
	"strings"
	"testing"
)

func reviewMember(t *testing.T, h *server, path string, block bool) catalog.RemovalReview {
	t.Helper()
	raw := expect(t, call(h, "POST", path+"/removal", fmt.Sprintf(`{"block":%t}`, block)), 200)
	var review catalog.RemovalReview
	if err := json.Unmarshal([]byte(raw), &review, json.RejectUnknownMembers(true)); err != nil || !hash.MatchString(review.Revision) {
		t.Fatal(raw, err)
	}
	return review
}

func commitMember(t *testing.T, h *server, path string, review catalog.RemovalReview, block bool, status int) {
	t.Helper()
	expect(t, call(h, "POST", path+"/removal", fmt.Sprintf(`{"block":%t,"revision":%q}`, block, review.Revision)), status)
}

func TestRemovalReviewBindsHiddenRoutesAndDocumentGrants(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	inviteAndJoin(t, h, team.ID)
	org, err := h.catalog.CreateOrganization(t.Context(), b.UserID, "비공개 명단")
	if err != nil {
		t.Fatal(err)
	}
	path := organizationsPath + "/" + team.ID + "/members/" + b.UserID
	expect(t, requestAs(h, otherToken, "POST", path+"/removal", `{"block":true}`), 403)
	body := fmt.Sprintf(`{"organizationID":%q,"requestID":%q,"name":"대상","access":[]}`, team.ID, uid(503))
	space := defaultResult(t, call(h, "POST", spaces, body))
	expect(t, call(h, "POST", spaces+"/"+space.ID+"/changes", strings.ReplaceAll(seed, ws, space.ID)), 200)
	db := fixtureDB(t, h)
	sqlExec(t, db, "INSERT INTO organization_grants VALUES(?,?, 'viewer')", space.ID, org.ID)
	sqlExec(t, db, "INSERT INTO grants VALUES(?,?,'',?,'editor')", uid(600), space.ID, b.UserID)
	review := reviewMember(t, h, path, false)
	if len(review.Spaces) != 1 || review.Spaces[0].After != "editor" || review.Spaces[0].Direct != "editor" {
		t.Fatal(review)
	}
	commitMember(t, h, path, review, true, 409)
	expect(t, call(h, "PUT", path, `{"expected":"member","role":"admin"}`), 200)
	commitMember(t, h, path, review, false, 409)
	expect(t, call(h, "PUT", path, `{"expected":"admin","role":"member"}`), 200)
	block := reviewMember(t, h, path, true)
	sqlExec(t, db, "UPDATE organization_grants SET role='editor' WHERE workspace_id=?", space.ID)
	commitMember(t, h, path, review, false, 409)
	commitMember(t, h, path, block, true, 409)
	block = reviewMember(t, h, path, true)
	sqlExec(t, db, "INSERT INTO grants VALUES(?,?,?,?,'viewer')", uid(601), space.ID, uid(602), b.UserID)
	commitMember(t, h, path, block, true, 409)
	block = reviewMember(t, h, path, true)
	if block.Spaces[0].After != "" || block.Spaces[0].Viewers != 1 || block.Spaces[0].Direct != "editor" {
		t.Fatal(block)
	}
	raw, _ := json.Marshal(block)
	for _, hidden := range []string{org.ID, org.Name, uid(602)} {
		if strings.Contains(string(raw), hidden) {
			t.Fatal("private route exposed")
		}
	}
	sqlExec(t, db, "UPDATE grants SET role='editor' WHERE id=?", uid(601))
	commitMember(t, h, path, block, true, 409)
	block = reviewMember(t, h, path, true)
	if block.Spaces[0].Editors != 1 || block.Spaces[0].Viewers != 0 {
		t.Fatal(block)
	}
	commitMember(t, h, path, block, true, 200)
	expect(t, requestAs(h, otherToken, "GET", spaces+"/"+space.ID, ""), 404)
	var grants int
	if err := db.QueryRow("SELECT count(*) FROM grants WHERE user_id=?", b.UserID).Scan(&grants); err != nil || grants != 0 {
		t.Fatal(err, grants)
	}
}
