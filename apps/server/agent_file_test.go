package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/comments"
)

func TestAgentLinkedFileChanges(t *testing.T) {
	const old, updated = "교체 전 본문", "교체 후 본문"
	for _, tc := range []struct {
		name               string
		changeTurn, fileID int
		shared, retry      bool
	}{
		{"before read", 1, 40, false, true},
		{"before publication", 2, 40, false, true},
		{"unrelated file", 1, 41, false, false},
		{"document share with inline attachment", 1, 40, true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h, a := mentionFixture(t)
			for _, data := range []string{old, updated} {
				expect(t, call(h, "PUT", prefix+"/assets/"+checksum(data), data), 204)
			}
			file := func(id int, data string) string {
				base := ""
				if data == updated {
					base = fmt.Sprintf(`"base":%q,`, uid(2))
				}
				return fmt.Sprintf(`{"id":%q,%s"kind":"file","name":"회의록 %d.txt","asset":%q,"rows":[],"removed":[]}`, uid(id), base, id, checksum(data))
			}
			row := strings.Replace(line(20, 0, "선택"), `]}`, `,{"type":"link","file_id":"`+uid(40)+`"}]}`, 1)
			save := func(op, data string) {
				t.Helper()
				payload := strings.Replace(withFiles(op, data), "image/png", "text/plain", 1)
				expect(t, call(h, "POST", changes, payload), 200)
			}
			save(op(2, file(40, old), file(41, old), document(10, 1, row)), old)
			target, want := "회의록 40.txt", old
			if tc.shared {
				guest := login(t, h, "c", thirdToken)
				expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
				target, want = "readme.txt", "파일에서만 볼 수 있음"
			}
			expect(t, call(h, "POST", commentsPath, agentQuestion(a, true)), 200)
			turns := 0
			retry := false
			h.agentModels.HTTP.Transport = replyModel(func(raw string) string {
				turns++
				if !retry && turns == tc.changeTurn {
					save(op(3, file(tc.fileID, updated)), updated)
				}
				if turns == 1 {
					if tc.shared && strings.Contains(raw, "회의록") {
						t.Fatal("unexpected linked file")
					}
					for _, resource := range modelAgentInput(t, raw).Resources {
						if resource.Label == "Text file: "+target {
							return fmt.Sprintf(`{"choices":[{"message":{"tool_calls":[{"id":"call","type":"function","function":{"name":"read","arguments":%q}}]}}]}`, `{"link":"`+resource.Link+`"}`)
						}
					}
					t.Fatal("missing file", target)
				}
				if !strings.Contains(raw, want) || retry && strings.Contains(raw, old) {
					t.Error("wrong file content")
				}
				return modelReply
			})
			processAgent(t, h)
			if tc.retry {
				if turns != tc.changeTurn || len(commentPage(t, h, testToken, 1).Events) != 0 {
					t.Fatal("continued after file change")
				}
				var list struct {
					Runs []comments.Run `json:"runs"`
				}
				runs := prefix + "/agent-runs"
				raw := expect(t, call(h, "GET", runs+"?document="+uid(10), ""), 200)
				if json.Unmarshal([]byte(raw), &list) != nil || len(list.Runs) != 1 || list.Runs[0].Status != "failed" {
					t.Fatal(raw)
				}
				expect(t, call(h, "POST", runs+"/"+list.Runs[0].ID+"/retry", ""), 204)
				retry, turns, want = true, 0, updated
				processAgent(t, h)
			}
			if events := commentPage(t, h, testToken, 1).Events; turns != 2 || len(events) != 1 || !events[0].IsAgent {
				t.Fatal("missing reply")
			}
		})
	}
}
