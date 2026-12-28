package main

import (
	"database/sql"
	"fmt"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func reviewDB(t *testing.T, h *server) *sql.DB {
	t.Helper()
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return db
}

func TestAgentInvalidOrUnrequestedEdits(t *testing.T) {
	for name, edits := range map[string]string{
		"unsupported caller": `{"kind":"delete","target":"s1"}`,
		"foreign row":        fmt.Sprintf(`{"kind":"delete","target":%q}`, uid(22)),
		"invalid hierarchy":  `{"kind":"create_document","name":"비공개","text":"내용\n\t\t잘못된 깊이"}`,
		"duplicate name":     `{"kind":"create_file","name":"문서 10","text":"덮어쓰기"}`,
		"unicode collision":  `{"kind":"create_file","name":"한","text":"1"},{"kind":"create_file","name":"한","text":"2"}`,
		"unsafe name":        `{"kind":"create_file","name":"../path","text":"이 경로는 불가"}`,
		"unread file":        `{"kind":"update_file","target":"s1","text":"교체"}`,
		"one invalid edit":   `{"kind":"update","target":"s1","text":"변경"},{"kind":"delete","target":"r1"}`,
		"reused quote":       `{"kind":"update","target":"s1","text":"선택 바꿈"},{"kind":"update","target":"s1","text":"또 변경"}`,
	} {
		t.Run(name, func(t *testing.T) {
			h, a := mentionFixture(t)
			raw := agentQuestion(a, false)
			if name != "unsupported caller" {
				raw = editRequest(raw)
			}
			expect(t, call(h, "POST", commentsPath, raw), 200)
			h.agentModels.HTTP.Transport = replyModel(func(string) string { return editCall(edits) })
			processAgent(t, h)
			page := reviewActivity(t, h, testToken)
			if len(page.Proposals) != 0 || len(page.Runs) != 1 || page.Runs[0].Status != "failed" ||
				len(events(t, h, 1).Events) != 0 || len(commentPage(t, h, testToken, 1).Events) != 0 {
				t.Fatal("invalid proposal made progress", page)
			}
		})
	}
}

func TestAgentProposalWithdrawn(t *testing.T) {
	for _, reason := range []string{"reject", "request edited", "request deleted", "resolved then reopened",
		"earlier message edited", "configuration changed", "expired", "membership removed"} {
		t.Run(reason, func(t *testing.T) {
			h, a := mentionFixture(t)
			author := login(t, h, "b", otherToken)
			post := agentQuestion(a, false)
			if reason == "earlier message edited" {
				expect(t, call(h, "POST", commentsPath, singleRowQuestion(30, 10, 20, "선택", "먼저 쓴 말")), 200)
				post = mentionPost(response(31, `"body":"@편집자 요청"`), a)
			}
			expect(t, requestAs(h, otherToken, "POST", commentsPath, editRequest(post)), 200)
			h.agentModels.HTTP.Transport = replyModel(func(string) string { return editCall(`{"kind":"delete","target":"s1"}`) })
			p := pendingEdit(t, h, otherToken)
			action := agentRunsPath + "/" + p.ID
			expect(t, requestAs(h, otherToken, "POST", action+"/retry", ""), 409)
			status := 409
			switch reason {
			case "reject":
				expect(t, requestAs(h, otherToken, "POST", action+"/reject", ""), 204)
			case "request edited":
				expect(t, requestAs(h, otherToken, "POST", commentsPath, commentEdit(32, 30, `"body":"수정"`)), 200)
			case "request deleted":
				expect(t, requestAs(h, otherToken, "POST", commentsPath, commentEdit(32, 30, `"deleted":true`)), 200)
			case "resolved then reopened":
				expect(t, call(h, "POST", commentsPath, response(32, `"resolved":true`)), 200)
				expect(t, call(h, "POST", commentsPath, response(33, `"resolved":false`)), 200)
			case "earlier message edited":
				expect(t, call(h, "POST", commentsPath, commentEdit(32, 30, `"body":"수정"`)), 200)
			case "configuration changed":
				sqlExec(t, fixtureDB(t, h), "UPDATE organization_agents SET revision=? WHERE id=?", uid(97), a.ID)
			case "expired":
				sqlExec(t, reviewDB(t, h), "UPDATE agent_proposals SET expires=unixepoch()")
			case "membership removed":
				workspace, err := h.catalog.Workspace(t.Context(), author.UserID, ws)
				if err != nil {
					t.Fatal(err)
				}
				expect(t, call(h, "DELETE", organizationsPath+"/"+workspace.OrganizationID+"/members/"+author.UserID, ""), 200)
				status = 404
			}
			expect(t, requestAs(h, otherToken, "POST", action+"/apply", ""), status)
			if status == 409 && len(reviewActivity(t, h, otherToken).Proposals) != 0 {
				t.Fatal("withdrawn preview remained active")
			}
			if len(events(t, h, 1).Events) != 0 {
				t.Fatal("withdrawn edit was applied")
			}
		})
	}
}

func TestAgentApprovalRollsBackEntireBatch(t *testing.T) {
	for _, reason := range []string{"document", "name", "invite", "receipt", "quota"} {
		t.Run(reason, func(t *testing.T) {
			h, a := mentionFixture(t)
			expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, true))), 200)
			h.agentModels.HTTP.Transport = replyModel(func(string) string {
				return editCall(`{"kind":"create_file","name":"비공개.txt","text":"임시 본문"},
					{"kind":"create_document","name":"추가 문서","text":"추가 행"},
					{"kind":"update","target":"cursor","text":"교체"}`)
			})
			p := pendingEdit(t, h, testToken)
			status, after, commentsAfter := 409, 1, 1
			switch reason {
			case "document":
				expect(t, call(h, "POST", changes, op(2, document(10, 1, line(20, 0, "내 편집")))), 200)
				after = 2
			case "name":
				expect(t, call(h, "POST", changes, op(2, strings.Replace(folder(1), "새 폴더 1", "추가 문서", 1))), 200)
				after = 2
			case "invite":
				guest := login(t, h, "c", thirdToken)
				expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "editor")), 200)
			case "receipt":
				// Force failure after appendEvent and before the completion reply.
				post := strings.Replace(response(32, `"body":"다른 답글"`), uid(32), p.ID, 1)
				expect(t, call(h, "POST", commentsPath, post), 200)
				commentsAfter = 2
			case "quota":
				for _, u := range h.quota.usage {
					u.used = maxOrganizationBytes
				}
				status = 507
			}
			action := agentRunsPath + "/" + p.ID
			expect(t, call(h, "POST", action+"/apply", ""), status)
			if len(events(t, h, after).Events) != 0 || len(commentPage(t, h, testToken, commentsAfter).Events) != 0 ||
				strings.Contains(expect(t, call(h, "GET", prefix+"/entries", ""), 200), "비공개.txt") {
				t.Fatal("failed batch advanced durable storage")
			}
			expect(t, call(h, "GET", prefix+"/assets/"+checksum("임시 본문"), ""), 404)
			expect(t, call(h, "POST", action+"/reject", ""), 204)
		})
	}
}

func TestAgentConcurrentDecisions(t *testing.T) {
	for _, other := range []string{"apply", "reject"} {
		t.Run(other, func(t *testing.T) {
			h, a := mentionFixture(t)
			expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, false))), 200)
			h.agentModels.HTTP.Transport = replyModel(func(string) string { return editCall(`{"kind":"delete","target":"s1"}`) })
			p := pendingEdit(t, h, testToken)
			start := make(chan struct{})
			statuses := make(chan int, 2)
			for _, decision := range []string{"apply", other} {
				go func() {
					<-start
					statuses <- call(h, "POST", agentRunsPath+"/"+p.ID+"/"+decision, "").Code
				}()
			}
			close(start)
			got := []int{<-statuses, <-statuses}
			slices.Sort(got)
			edits := len(events(t, h, 1).Events)
			if !slices.Equal(got, []int{204, 409}) || edits > 1 || (other == "apply" && edits != 1) ||
				len(commentPage(t, h, testToken, 1).Events) != edits || len(reviewActivity(t, h, testToken).Proposals) != 0 {
				t.Fatal(got, edits)
			}
		})
	}
}

func TestAgentPreviewsCannotOverwriteEachOther(t *testing.T) {
	h, a := mentionFixture(t)
	expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, false))), 200)
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		return editCall(`{"kind":"update","target":"s1","text":"첫 제안"}`)
	})
	first := pendingEdit(t, h, testToken)
	next := mentionPost(response(31, `"body":"@편집자 다른 표현으로 바꿔 줘"`), a)
	expect(t, call(h, "POST", commentsPath, editRequest(next)), 200)
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		return editCall(`{"kind":"update","target":"s1","text":"두 번째 제안"}`)
	})
	processAgent(t, h)
	previews := reviewActivity(t, h, testToken).Proposals
	if len(previews) != 2 || previews[1].ID != first.ID || previews[0].Base != first.Base ||
		previews[0].MessageID != uid(31) || previews[0].ID == first.ID {
		t.Fatal("missing independent choices", previews)
	}
	expect(t, call(h, "POST", agentRunsPath+"/"+previews[0].ID+"/apply", ""), 204)
	expect(t, call(h, "POST", agentRunsPath+"/"+first.ID+"/apply", ""), 409)
	expect(t, call(h, "POST", agentRunsPath+"/"+first.ID+"/reject", ""), 204)
	delta := events(t, h, 1).Events
	if len(delta) != 1 || !strings.Contains(delta[0].Payload, "두 번째 제안 바깥말") ||
		len(commentPage(t, h, testToken, 2).Events) != 1 || len(reviewActivity(t, h, testToken).Proposals) != 0 {
		t.Fatal("stale change survived", delta)
	}
}
