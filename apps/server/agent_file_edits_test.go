package main

import (
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func linkedEditFixture(t *testing.T) (*server, catalog.Agent) {
	t.Helper()
	h, a := mentionFixture(t)
	// Two files with identical names and hashes. Only the nested one is linked.
	const initial = "기존 본문"
	expect(t, call(h, "PUT", prefix+"/assets/"+checksum(initial), initial), 204)
	file := fmt.Sprintf(`{"kind":"file","id":%q,"parent":%q,"name":"기록.md","asset":%q,"rows":[],"removed":[]}`,
		uid(40), uid(101), checksum(initial))
	other := fmt.Sprintf(`{"kind":"file","id":%q,"name":"기록.md","asset":%q,"rows":[],"removed":[]}`,
		uid(41), checksum(initial))
	row := strings.Replace(line(20, 0, "선택"), `]}`, `,{"type":"link","file_id":"`+uid(40)+`"}]}`, 1)
	payload := withFiles(op(2, folder(1), file, other, document(10, 1, row)), initial)
	expect(t, call(h, "POST", changes, strings.Replace(payload, "image/png", "text/plain", 1)), 200)
	return h, a
}

func TestAgentReplacesOnlyReviewedLinkedFile(t *testing.T) {
	const replacement = "새 내용\n가지 삭제 · 파일에 들어갈 문장"
	for _, scenario := range []string{"apply", "file replaced", "folder renamed", "document moved"} {
		t.Run(scenario, func(t *testing.T) {
			h, a := linkedEditFixture(t)
			var link string
			h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
				if link == "" {
					for _, resource := range modelAgentInput(t, raw).Resources {
						if resource.Editable {
							link = resource.Link
							return fmt.Sprintf(`{"choices":[{"message":{"tool_calls":[{"id":"read","type":"function",
								"function":{"name":"read","arguments":%q}}]}}]}`, `{"link":"`+link+`"}`)
						}
					}
					t.Fatal("no editable link")
				}
				if !strings.Contains(raw, "기존 본문") || strings.Contains(raw, "새 폴더 1") {
					t.Fatal("wrong scope for file read")
				}
				return editCall(fmt.Sprintf(`{"kind":"update_file","target":%q,"text":%q}`, link, replacement))
			})
			expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, true))), 200)
			p := pendingEdit(t, h, testToken)
			if !p.Destructive || !strings.Contains(p.Preview, "/새 폴더 1/기록.md") ||
				!strings.Contains(p.Preview, "\n│ 가지 삭제") {
				t.Fatal("ambiguous replacement preview", p)
			}
			path := agentRunsPath + "/" + p.ID + "/apply"
			var intervening string
			switch scenario {
			case "file replaced":
				const other = "다른 사람이 먼저 저장한 본문"
				expect(t, call(h, "PUT", prefix+"/assets/"+checksum(other), other), 204)
				entry := fmt.Sprintf(`{"kind":"file","id":%q,"base":%q,"parent":%q,"name":"기록.md",
					"asset":%q,"rows":[],"removed":[]}`, uid(40), uid(2), uid(101), checksum(other))
				intervening = withFiles(op(3, entry), other)
			case "folder renamed":
				entry := strings.Replace(folder(1), `"name":"새 폴더 1"`, `"base":"`+uid(2)+`","name":"바뀐 위치"`, 1)
				intervening = op(3, entry)
			case "document moved":
				entry := strings.Replace(document(10, 2, ""), `"name"`, `"parent":"`+uid(101)+`","name"`, 1)
				intervening = op(3, entry)
			}
			if intervening != "" {
				expect(t, call(h, "POST", changes, intervening), 200)
				expect(t, call(h, "POST", path, ""), 409)
				expect(t, call(h, "GET", prefix+"/assets/"+checksum(replacement), ""), 404)
				if len(events(t, h, 3).Events) != 0 || len(commentPage(t, h, testToken, 1).Events) != 0 {
					t.Fatal("stale replacement applied")
				}
				return
			}
			expect(t, call(h, "POST", path, ""), 204)
			delta := events(t, h, 2).Events
			if len(delta) != 1 {
				t.Fatal(delta)
			}
			result, err := parse([]byte(delta[0].Payload), ws)
			if err != nil || len(result.Changes) != 1 || result.Changes[0].ID != uid(40) ||
				result.Changes[0].Base == nil || *result.Changes[0].Base != uid(2) || len(result.Assets) != 1 ||
				result.Assets[0].Hash != checksum(replacement) {
				t.Fatal(result, err)
			}
			for _, content := range []string{"기존 본문", replacement} {
				if got := expect(t, call(h, "GET", prefix+"/assets/"+checksum(content), ""), 200); got != content {
					t.Fatal("wrong file contents")
				}
			}
		})
	}
}

func TestAgentCreatesEmptySiblings(t *testing.T) {
	h, a := mentionFixture(t)
	doc := strings.Replace(document(10, 1, ""), `"name"`, `"parent":"`+uid(101)+`","name"`, 1)
	expect(t, call(h, "POST", changes, op(2, folder(1), doc)), 200)
	expect(t, call(h, "POST", commentsPath, editRequest(agentQuestion(a, true))), 200)
	h.agentModels.HTTP.Transport = replyModel(func(string) string {
		return editCall(`{"kind":"create_document","name":"새 문서","text":""},
			{"kind":"create_file","name":"빈 파일.txt","text":""},
			{"kind":"create_file","name":"역시 빈 파일.txt","text":""}`)
	})
	p := pendingEdit(t, h, testToken)
	expect(t, call(h, "POST", agentRunsPath+"/"+p.ID+"/apply", ""), 204)
	list := events(t, h, 2).Events
	if len(list) != 1 {
		t.Fatal(list)
	}
	result, err := parse([]byte(list[0].Payload), ws)
	if err != nil || len(result.Changes) != 3 || len(result.Assets) != 1 ||
		len(result.Changes[0].Rows) != 1 || *result.Assets[0].Size != 0 {
		t.Fatal(result, err)
	}
	for _, c := range result.Changes {
		if c.Parent == nil || *c.Parent != uid(101) {
			t.Fatal("created outside the current document folder")
		}
	}
	expect(t, call(h, "GET", prefix+"/assets/"+checksum(""), ""), 200)
}
