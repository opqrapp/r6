package main

import (
	"fmt"
	"testing"
)

func TestAgentRunningWhileThreadChanges(t *testing.T) {
	for _, tc := range []struct {
		name       string
		target     int
		change     string
		wantAnswer bool
	}{
		{"history edited", 30, `"body":"수정"`, false},
		{"request deleted", 31, `"deleted":true`, false},
		{"later reply edited", 32, `"body":"수정"`, true},
		{"later reply deleted", 32, `"deleted":true`, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h, a := mentionFixture(t)
			expect(t, call(h, "POST", commentsPath, singleRowQuestion(30, 10, 20, "선택", "첫 글")), 200)
			expect(t, call(h, "POST", commentsPath, mentionPost(response(31, `"body":"@편집자 다듬어 줘"`), a)), 200)
			h.agentModels.HTTP.Transport = replyModel(func(string) string {
				expect(t, call(h, "POST", commentsPath, response(32, `"body":"나중 답글"`)), 200)
				edit := fmt.Sprintf(`"targetID":%q,%s`, uid(tc.target), tc.change)
				expect(t, call(h, "POST", commentsPath, response(33, edit)), 200)
				return modelReply
			})
			processAgent(t, h)
			events := commentPage(t, h, testToken, 4).Events
			if tc.wantAnswer && (len(events) != 1 || !events[0].IsAgent) || !tc.wantAnswer && len(events) != 0 {
				t.Fatalf("want answer=%t, events: %v", tc.wantAnswer, events)
			}
		})
	}
}

func TestAgentRemovalDuringReplyDoesNotReviveOnRejoin(t *testing.T) {
	for _, tc := range []struct {
		name, reply  string
		editDocument bool
	}{
		{"completed", modelReply, false},
		{"failed", "", false},
		{"completed after edit", modelReply, true},
		{"failed after edit", "", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h, a := mentionFixture(t)
			member := login(t, h, "b", otherToken)
			var org string
			if err := fixtureDB(t, h).QueryRow("SELECT organization_id FROM workspaces WHERE id=?", ws).Scan(&org); err != nil {
				t.Fatal(err)
			}
			expect(t, requestAs(h, otherToken, "POST", commentsPath, agentQuestion(a, tc.editDocument)), 200)
			h.agentModels.HTTP.Transport = replyModel(func(string) string {
				if tc.editDocument {
					edit := op(2, document(10, 1, line(20, 0, "선택 새 문장")))
					expect(t, call(h, "POST", changes, edit), 200)
				}
				expect(t, call(h, "DELETE", organizationsPath+"/"+org+"/members/"+member.UserID, ""), 200)
				return tc.reply
			})
			processAgent(t, h)
			inviteAndJoin(t, h, org)
			path := prefix + "/agent-runs?document=" + uid(10)
			if raw := expect(t, requestAs(h, otherToken, "GET", path, ""), 200); raw != `{"runs":[]}` {
				t.Fatal("cancelled run returned after rejoining", raw)
			}
			if got := commentPage(t, h, otherToken, 1); len(got.Events) != 0 {
				t.Fatal("unexpected answer after removal", got)
			}
		})
	}
}
