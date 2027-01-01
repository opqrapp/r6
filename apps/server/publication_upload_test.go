package main

import (
	"net/http/httptest"
	"testing"
	"time"
)

// A pending PUT must leave the global write lock and the workspace database
// available. Block the remote service until the concurrent operation finishes.
func duringObjectPut(t *testing.T, h *server, method, path, body string, change func()) *httptest.ResponseRecorder {
	t.Helper()
	started, resume := make(chan struct{}), make(chan struct{})
	done := make(chan *httptest.ResponseRecorder, 1)
	h.objects = revokingPrivateStore{newMemoryObjects(), func() {
		close(started)
		select {
		case <-resume:
		case <-time.After(5 * time.Second):
			t.Error("concurrent change blocked on object upload")
		}
	}}
	go func() { done <- call(h, method, path, body) }()
	select {
	case <-started:
	case w := <-done:
		t.Fatalf("upload not started: %d %s", w.Code, w.Body.String())
	case <-time.After(5 * time.Second):
		t.Fatal("upload not started")
	}
	change()
	close(resume)
	return <-done
}

func TestPublicationUploadRechecksAccessAndSource(t *testing.T) {
	for _, action := range []string{"logout", "edit"} {
		t.Run(action, func(t *testing.T) {
			h := serve(t, t.TempDir())
			login(t, h, "b", otherToken)
			expect(t, call(h, "POST", changes, seed), 200)
			id := uid(74)
			tab := tabsPath + "/" + id
			web := prefix + "/private-publications/" + id
			expect(t, call(h, "POST", tab, tabChange(70, 0, "write", privateArchiveFixture("legacy"))), 200)
			create := webCreate(readerManage(t, h, web, "").Current.Source)
			w := duringObjectPut(t, h, "PUT", web, create, func() {
				expect(t, requestAs(h, otherToken, "DELETE", "/v1/session", ""), 204)
				if action == "logout" {
					expect(t, call(h, "DELETE", "/v1/session", ""), 204)
				} else {
					expect(t, call(h, "POST", tab, tabChange(70, 1, "write", `{"name":"changed","isSaved":true,"rows":[{"id":"`+uid(20)+`","depth":0,"content":[]}]}`)), 200)
				}
			})
			if action == "logout" {
				expect(t, w, 401)
				login(t, h, "a", testToken)
			} else {
				expect(t, w, 409)
			}
			if state := webManagement(t, h, web, ""); state.Path != "" {
				t.Fatal("stale edition was published")
			}
		})
	}
}

func TestAgentUploadRechecksDecision(t *testing.T) {
	for _, action := range []string{"reject", "logout", "apply"} {
		t.Run(action, func(t *testing.T) {
			h, a := mentionFixture(t)
			h.agentModels.HTTP.Transport = replyModel(func(string) string { return editCall(`{"kind":"create_file","name":"new.txt","text":"original"}`) })
			expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, true))), 200)
			p := pendingEdit(t, h, testToken)
			path := agentRunsPath + "/" + p.ID
			w := duringObjectPut(t, h, "POST", path+"/apply", "", func() {
				expect(t, requestAs(h, otherToken, "DELETE", "/v1/session", ""), 204)
				switch action {
				case "reject":
					expect(t, call(h, "POST", path+"/reject", ""), 204)
				case "logout":
					expect(t, call(h, "DELETE", "/v1/session", ""), 204)
				}
			})
			switch action {
			case "logout":
				expect(t, w, 401)
				login(t, h, "a", testToken)
			case "reject":
				expect(t, w, 409)
			case "apply":
				expect(t, w, 204)
				expect(t, call(h, "GET", prefix+"/assets/"+checksum("original"), ""), 200)
				return
			}
			expect(t, call(h, "GET", prefix+"/assets/"+checksum("original"), ""), 404)
		})
	}
}
