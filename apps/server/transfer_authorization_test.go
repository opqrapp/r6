package main

import (
	"encoding/json/v2"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func TestTransferSavedPersonal(t *testing.T) {
	for _, mode := range []string{"move", "copy", "mixed"} {
		t.Run(mode, func(t *testing.T) {
			h := serve(t, t.TempDir())
			team := createTeam(t, h)
			sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, other)
			expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "기준 문서")))), 200)
			expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
			path := tabsPath + "/" + uid(12)
			archive := fmt.Sprintf(`{"name":"출시안","isSaved":true,"location":null,"files":[],
              "rows":[{"id":%q,"depth":0,"content":[{"type":"text","text":"개인 본문"}]},
              {"id":%q,"depth":1,"content":[{"type":"link","file_id":%q,"name":"문서 10"}]}]}`, uid(30), uid(31), uid(10))
			in := transferRequest{RequestID: uid(77), Destination: other, Entries: []string{uid(12)}, Move: mode != "copy", Preview: true, Private: map[string]int64{uid(12): 1}}
			sendTransfer(t, h, in, 409, "conflict")
			expect(t, call(h, "POST", path, tabChange(80, 0, "write", archive)), 200)
			if mode == "mixed" {
				in.Entries = append(in.Entries, uid(10))
			}
			preview := sendTransfer(t, h, in, 200, "")
			if preview.Names[uid(12)] != "출시안" || (preview.ExternalLinks == 0) != (mode == "mixed") {
				t.Fatal(preview)
			}
			expect(t, call(h, "GET", path, ""), 200)
			in.Preview, in.Token = false, preview.Token
			got := sendTransfer(t, h, in, 200, "")
			if got.SourceRetained || got.IDs[uid(12)] != preview.IDs[uid(12)] {
				t.Fatal(got)
			}
			sendTransfer(t, h, in, 200, "")
			if in.Move {
				expect(t, call(h, "GET", path, ""), 410)
			} else {
				expect(t, call(h, "GET", path, ""), 200)
			}
			dst, err := readPage(t.Context(), filepath.Join(h.root, other), 1)
			if err != nil || len(dst.Events) != 1 {
				t.Fatal(err, dst)
			}
			payload := dst.Events[0].Payload
			if !strings.Contains(payload, "개인 본문") || strings.Contains(payload, uid(12)) || strings.Contains(payload, uid(10)) ||
				(mode == "mixed") != strings.Contains(payload, `"file_id":`) {
				t.Fatal(payload)
			}
			for _, event := range events(t, h, 0).Events {
				if strings.Contains(event.Payload, "개인 본문") || strings.Contains(event.Payload, uid(12)) {
					t.Fatal("private data in shared log", event)
				}
			}
		})
	}
}

func TestTransferPrivateRevisionAndAttachment(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, op(1, folder(1))), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(2)), other)), 200)
	path := tabsPath + "/" + uid(12)
	data := "abc"
	archive := fmt.Sprintf(`{"name":"자료","isSaved":true,
		"files":[{"id":%q,"asset":{"hash":%q,"size":3,"format":"txt"},"bytes":"YWJj"}],
		"rows":[{"id":%q,"depth":0,"content":[{"type":"file","asset_id":%q,"name":"내용.txt"}]}]}`,
		uid(36), checksum(data), uid(30), uid(36))
	in := transferRequest{RequestID: uid(91), Destination: other, Entries: []string{uid(12)},
		Move: true, Preview: true, Private: map[string]int64{uid(12): 1}}
	draft := strings.Replace(archive, "true", "false", 1)
	expect(t, call(h, "POST", path, tabChange(80, 0, "write", draft)), 200)
	sendTransfer(t, h, in, 400, "")
	expect(t, call(h, "POST", path, tabChange(80, 1, "write", archive)), 200)
	in.Private[uid(12)] = 2
	view := sendTransfer(t, h, in, 200, "")
	in.Preview, in.Token = false, view.Token
	assetPath := moveToOther + "/assets/" + checksum(data)
	expect(t, call(h, "GET", assetPath, ""), 404)
	expect(t, call(h, "POST", path, tabChange(80, 2, "write", strings.Replace(archive, "자료", "새 자료", 1))), 200)
	sendTransfer(t, h, in, 409, "conflict")
	expect(t, call(h, "GET", assetPath, ""), 404)
	expect(t, call(h, "GET", path, ""), 200)
	in.Preview, in.Token, in.Private[uid(12)] = true, "", 3
	latest := sendTransfer(t, h, in, 200, "")
	in.Preview, in.Token = false, latest.Token
	sendTransfer(t, h, in, 200, "")
	if got := expect(t, call(h, "GET", assetPath, ""), 200); got != data {
		t.Fatal("private attachment changed")
	}
	expect(t, call(h, "GET", path, ""), 410)
}

func TestTransferApprovalIsBoundToOneReview(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	team := createTeam(t, h)
	db := fixtureDB(t, h)
	sqlExec(t, db, "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
	dest := uid(501)
	sqlExec(t, db, "INSERT INTO workspaces VALUES(?,?,?,?,?)", dest, b.PersonalOrganizationID, "개인 자료", b.UserID, dest)
	inviteAndJoin(t, h, team.ID)
	expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(document(10, 0, line(20, 0, "비공개 내용"))))), 200)
	expect(t, requestAs(h, otherToken, "POST", spaces+"/"+dest+"/changes", forAlias(op(1, folder(3)), dest)), 200)
	send := func(in transferRequest, status int) transferResult {
		t.Helper()
		raw, err := json.Marshal(in)
		if err != nil {
			t.Fatal(err)
		}
		body := expect(t, requestAs(h, otherToken, "POST", prefix+"/transfers", string(raw)), status)
		var out transferResult
		if status == 200 && json.Unmarshal([]byte(body), &out) != nil {
			t.Fatal(body)
		}
		return out
	}
	in := transferRequest{RequestID: uid(71), Destination: dest, Entries: []string{uid(101)}, Preview: true}
	first := send(in, 200)
	if first.Approval != "required" {
		t.Fatal(first)
	}
	in.Preview, in.Token = false, first.Token
	send(in, 403)
	in.Approval = "request"
	wait := send(in, 200)
	if wait.Approval != "pending" || !uuid.MatchString(wait.ApprovalID) || wait.ApprovalID == in.RequestID {
		t.Fatal(wait)
	}
	path := prefix + "/transfer-approvals"
	body := expect(t, call(h, "GET", path, ""), 200)
	if strings.Contains(body, dest) || strings.Contains(body, "비공개 내용") || !strings.Contains(body, "문서 10") || !strings.Contains(body, b.Email) {
		t.Fatal(body)
	}
	action := func(id, verb string) string { return fmt.Sprintf(`{"id":%q,"action":%q}`, id, verb) }
	expect(t, requestAs(h, otherToken, "POST", path, action(wait.ApprovalID, "approve")), 403)
	expect(t, requestAs(h, otherToken, "POST", path, action(wait.ApprovalID, "cancel")), 200)
	current := send(in, 200)
	if current.ApprovalID == wait.ApprovalID {
		t.Fatal("stale approval was reused")
	}
	expect(t, call(h, "POST", path, action(wait.ApprovalID, "approve")), 409)
	expect(t, call(h, "POST", path, action(current.ApprovalID, "approve")), 200)
	in.Token, in.Approval, in.Preview, in.RequestID = "", "", true, uid(72)
	in.Move = true
	if send(in, 200).Approval != "required" {
		t.Fatal("copy approval allowed a move")
	}
	in.Move = false
	approved := send(in, 200)
	if approved.Approval != "approved" || approved.Token != first.Token {
		t.Fatal(approved)
	}
	in.Preview, in.Token = false, approved.Token
	send(in, 200)
	send(in, 200)
	if list := expect(t, call(h, "GET", path, ""), 200); list != "[]" {
		t.Fatal(list)
	}
	in.RequestID, in.Preview, in.Token = uid(73), true, ""
	if send(in, 200).Approval != "required" {
		t.Fatal("approval not consumed")
	}
}
