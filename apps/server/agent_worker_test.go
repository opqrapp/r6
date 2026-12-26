package main

import (
	"encoding/base64"
	"encoding/json/v2"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

type replyModel func(string) string

func (f replyModel) RoundTrip(req *http.Request) (*http.Response, error) {
	raw, err := io.ReadAll(req.Body)
	if err != nil {
		return nil, err
	}
	return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(f(string(raw))))}, nil
}

const modelReply = `{"choices":[{"message":{"role":"assistant","content":"답변 @편집자"}}]}`

func mentionFixture(t *testing.T) (*server, catalog.Agent) {
	t.Helper()
	t.Setenv("R6_AGENT_ENCRYPTION_KEY", base64.StdEncoding.EncodeToString(make([]byte, 32)))
	h := serve(t, t.TempDir())
	team := createTeam(t, h)
	login(t, h, "b", otherToken)
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
	path := organizationsPath + "/" + team.ID
	expect(t, call(h, "PUT", path+"/members", `{"email":"b@example.invalid"}`), 200)
	raw := expect(t, call(h, "POST", path+"/agents", `{"name":"편집자","model":"fake","baseURL":"https://model.example/v1","token":"test-model-token","prompt":"문장 다듬기"}`), 200)
	var list struct {
		Agents []catalog.Agent `json:"agents"`
	}
	if err := json.Unmarshal([]byte(raw), &list); err != nil || len(list.Agents) != 1 {
		t.Fatal(err, raw)
	}
	file := "파일에서만 볼 수 있음"
	digest := checksum(file)
	expect(t, call(h, "PUT", prefix+"/assets/"+digest, file), 204)
	row := line(21, 1, "다른 행")
	row = strings.Replace(row, `]}`, `,{"type":"file","name":"readme.txt","asset_id":"`+digest+`"}]}`, 1)
	doc := document(10, 0, line(20, 0, "선택 바깥말")+","+row)
	body := strings.Replace(op(1, doc, document(11, 0, line(22, 0, "다른 문서"))), `"assets":[]`,
		fmt.Sprintf(`"assets":[{"hash":%q,"size":%d,"format":"text/plain"}]`, digest, len(file)), 1)
	expect(t, call(h, "POST", changes, body), 200)
	return h, list.Agents[0]
}

func agentQuestion(a catalog.Agent, withoutSelection bool) string {
	root := singleRowQuestion(30, 10, 20, "선택", "@편집자 다듬어 줘")
	if withoutSelection {
		root = strings.Replace(root, `"segments"`, `"withoutSelection":true,"segments"`, 1)
	}
	return mentionPost(root, a)
}

func mentionPost(post string, a catalog.Agent) string {
	return strings.TrimSuffix(post, "}") + fmt.Sprintf(`,"mentions":[%q],"mentionRanges":[[0,4,0]],"agentRevisions":{%q:%q}}`, a.ID, a.ID, a.Revision)
}

func processAgent(t *testing.T, h *server) {
	t.Helper()
	if err := h.handleAgent(t.Context(), ws, "test"); err != nil {
		t.Fatal(err)
	}
}

func TestAgentReplyUsesOnlySelectionAndLiveThread(t *testing.T) {
	h, a := mentionFixture(t)
	raw := expect(t, requestAs(h, otherToken, "GET", membersPath+"?document="+uid(10), ""), 200)
	if !strings.Contains(raw, a.ID) || strings.Contains(raw, "model.example") {
		t.Fatal(raw)
	}
	post := agentQuestion(a, false)
	for range 2 {
		expect(t, requestAs(h, otherToken, "POST", commentsPath, post), 200)
	}
	calls := 0
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		calls++
		for _, hidden := range []string{"tools", "바깥말", "다른 행", "다른 문서", "readme.txt", "삭제될 내용", "이전 내용", "@example.invalid"} {
			if strings.Contains(raw, hidden) {
				t.Errorf("unexpected %q in %s", hidden, raw)
			}
		}
		if !strings.Contains(raw, "선택") || !strings.Contains(raw, "문장 다듬기") {
			t.Error(raw)
		}
		if calls == 2 && (!strings.Contains(raw, "답변") || !strings.Contains(raw, "최신 내용")) {
			t.Error(raw)
		}
		return modelReply
	})
	processAgent(t, h)
	processAgent(t, h)
	page := commentPage(t, h, otherToken, 0)
	if calls != 1 || len(page.Events) != 2 || !page.Events[1].IsAgent || page.Events[1].AuthorID != a.ID || page.Events[1].ThreadID != uid(30) {
		t.Fatal(calls, page)
	}
	expect(t, call(h, "POST", commentsPath, response(32, `"body":"이전 내용"`)), 200)
	expect(t, call(h, "POST", commentsPath, response(33, `"body":"최신 내용","targetID":"`+uid(32)+`"`)), 200)
	expect(t, call(h, "POST", commentsPath, response(34, `"body":"삭제될 내용"`)), 200)
	expect(t, call(h, "POST", commentsPath, response(35, `"deleted":true,"targetID":"`+uid(34)+`"`)), 200)
	expect(t, call(h, "POST", commentsPath, mentionPost(response(36, `"body":"@편집자 다시"`), a)), 200)
	processAgent(t, h)
	if calls != 2 || len(commentPage(t, h, testToken, 7).Events) != 1 {
		t.Fatal("follow-up missing")
	}
}

func TestAgentReadCurrentDocumentAndFileOnDemand(t *testing.T) {
	for n, want := range []string{"다른 행", "선택 바깥말", "다른 행", "파일에서만 볼 수 있음"} {
		t.Run(fmt.Sprint(n), func(t *testing.T) {
			h, a := mentionFixture(t)
			expect(t, call(h, "POST", commentsPath, agentQuestion(a, true)), 200)
			calls := 0
			h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
				calls++
				if strings.Contains(raw, "다른 문서") {
					t.Error(raw)
				}
				if calls == 1 {
					link := fmt.Sprintf("r6://document/%s/%d", uid(10), n+1)
					if !strings.Contains(raw, link) || !strings.Contains(raw, "readme.txt") || !strings.Contains(raw, "tools") ||
						strings.Contains(raw, "선택") || strings.Contains(raw, "파일에서만") {
						t.Error(raw)
					}
					return fmt.Sprintf(`{"choices":[{"message":{"role":"assistant","content":null,"tool_calls":[{"id":"tool1","type":"function","function":{"name":"read","arguments":%q}}]}}]}`, `{"link":"`+link+`"}`)
				}
				if !strings.Contains(raw, want) {
					t.Error(raw)
				}
				return modelReply
			})
			processAgent(t, h)
			if calls != 2 || len(commentPage(t, h, testToken, 0).Events) != 2 {
				t.Fatalf("tool call failed %d", calls)
			}
		})
	}
}

func TestAgentScopeAndFailureRetry(t *testing.T) {
	h, a := mentionFixture(t)
	post := agentQuestion(a, true)
	expect(t, call(h, "POST", commentsPath, strings.Replace(post, a.Revision, uid(90), 1)), 409)
	expect(t, call(h, "POST", commentsPath, strings.Replace(post, `"body"`, `"isAgent":true,"body"`, 1)), 400)
	expect(t, call(h, "POST", commentsPath, post), 200)
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		return `{"choices":[{"message":{"role":"assistant","tool_calls":[{"id":"x","type":"function","function":{"name":"read","arguments":"{\"link\":\"r6://document/other/1\"}"}}]}}]}`
	})
	processAgent(t, h)
	path := prefix + "/agent-runs"
	q := "?document=" + uid(10) + "&thread=" + uid(30)
	raw := expect(t, call(h, "GET", path+q, ""), 200)
	var list struct {
		Runs []comments.Run `json:"runs"`
	}
	if json.Unmarshal([]byte(raw), &list) != nil || len(list.Runs) != 1 || list.Runs[0].Status != "failed" {
		t.Fatal(raw)
	}
	retry := path + "/" + list.Runs[0].ID + "/retry"
	expect(t, requestAs(h, otherToken, "POST", retry, ""), 409)
	expect(t, call(h, "POST", retry, ""), 204)
	expect(t, call(h, "POST", retry, ""), 409)
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		expect(t, call(h, "POST", commentsPath, response(31, `"resolved":true`)), 200)
		return modelReply
	})
	processAgent(t, h)
	if got := expect(t, call(h, "GET", path+q, ""), 200); got != `{"runs":[]}` {
		t.Fatal(got)
	}
	if got := commentPage(t, h, testToken, 1); len(got.Events) != 1 || got.Events[0].Resolved == nil {
		t.Fatal(got)
	}
}

func TestAgentGuestCannotInvokeOrExposeHiddenQuote(t *testing.T) {
	h, a := mentionFixture(t)
	guest := login(t, h, "c", thirdToken)
	expect(t, call(h, "POST", commentsPath, singleRowQuestion(30, 10, 20, "숨겨야 할 인용", "대화")), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "editor")), 200)
	alias := spaces + "/" + guestWorkspace(t, h, thirdToken).ID
	post := mentionPost(response(32, `"body":"@편집자 정리"`), a)
	expect(t, requestAs(h, thirdToken, "POST", alias+"/comments", post), 409)
	expect(t, call(h, "POST", commentsPath, post), 200)
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		if strings.Contains(raw, "숨겨야") || strings.Contains(raw, "tools") {
			t.Error(raw)
		}
		return modelReply
	})
	processAgent(t, h)
	if guestPage := commentPageAt(t, h, thirdToken, alias+"/comments", 2); len(guestPage.Events) != 1 || !guestPage.Events[0].IsAgent {
		t.Fatal(guestPage)
	}
}

func TestAgentUnknownResultAfterRestart(t *testing.T) {
	h, a := mentionFixture(t)
	expect(t, call(h, "POST", commentsPath, agentQuestion(a, false)), 200)
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := comments.Claim(t.Context(), db, "prior"); err != nil {
		t.Fatal(err)
	}
	processAgent(t, h)
	if raw := expect(t, call(h, "GET", prefix+"/agent-runs?document="+uid(10), ""), 200); !strings.Contains(raw, "failed") {
		t.Fatal(raw)
	}
}

func TestAgentWorkerCompletesOnceAfterLostReceipt(t *testing.T) {
	h, a := mentionFixture(t)
	post := agentQuestion(a, false)
	ready := make(chan struct{}, 2)
	release := make(chan struct{})
	var calls atomic.Int32
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		calls.Add(1)
		ready <- struct{}{}
		select {
		case <-release:
		case <-time.After(3 * time.Second):
			return ""
		}
		return modelReply
	})
	stop := h.startAgents()
	defer stop()
	expect(t, call(h, "POST", commentsPath, post), 200)
	select {
	case <-ready:
	case <-time.After(3 * time.Second):
		t.Fatal("worker did not start")
	}
	expect(t, call(h, "POST", commentsPath, post), 200)
	if got := commentPage(t, h, testToken, 0); len(got.Events) != 1 {
		t.Fatal(got)
	}
	close(release)
	var event comments.Page
	raw := expect(t, call(h, "GET", commentsPath+"?wait=3&after=1", ""), 200)
	if err := json.Unmarshal([]byte(raw), &event); err != nil {
		t.Fatal(err)
	}
	if len(event.Events) != 1 || !event.Events[0].IsAgent || calls.Load() != 1 {
		t.Fatal(event, calls.Load())
	}
}

func TestAgentQueuedRequestCannotReadLaterPosts(t *testing.T) {
	h, a := mentionFixture(t)
	expect(t, call(h, "POST", commentsPath, agentQuestion(a, false)), 200)
	expect(t, call(h, "POST", commentsPath, response(33, `"body":"나중에 추가한 말"`)), 200)
	h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
		if strings.Contains(raw, "나중에") {
			t.Fatal("included a later message")
		}
		return modelReply
	})
	processAgent(t, h)
	if !commentPage(t, h, testToken, 2).Events[0].IsAgent {
		t.Fatal("no reply")
	}
}

func TestAgentRequestCannotFollowChangedSettings(t *testing.T) {
	h, a := mentionFixture(t)
	post := agentQuestion(a, true)
	expect(t, call(h, "POST", commentsPath, post), 200)
	sqlExec(t, fixtureDB(t, h), "UPDATE organization_agents SET revision=? WHERE id=?", uid(91), a.ID)
	h.agentModels.HTTP.Transport = replyModel(func(string) string { t.Fatal("model was called"); return "" })
	processAgent(t, h)
	expect(t, call(h, "POST", commentsPath, post), 200)
	if got := commentPage(t, h, testToken, 0); len(got.Events) != 1 {
		t.Fatal(got)
	}
}
