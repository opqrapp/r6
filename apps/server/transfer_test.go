package main

import (
	"encoding/json/v2"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

const moveToOther = "/v1/workspaces/" + other

func sendTransfer(t *testing.T, h *server, in transferRequest, status int, code string) transferResult {
	t.Helper()
	raw, err := json.Marshal(in)
	if err != nil {
		t.Fatal(err)
	}
	body := expect(t, call(h, "POST", prefix+"/transfers", string(raw)), status)
	var result transferResult
	if status == 200 {
		if err := json.Unmarshal([]byte(body), &result); err != nil || !hash.MatchString(result.Token) {
			t.Fatal(err, body)
		}
	} else if !strings.Contains(body, code) {
		t.Fatal(body, code)
	}
	return result
}

func TestTransferFolderSnapshotAndRetry(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	const original = "고정 이미지"
	const latest = "최신 파일"
	for _, data := range []string{original, latest} {
		expect(t, call(h, "PUT", prefix+"/assets/"+checksum(data), data), 204)
	}
	file := fmt.Sprintf(`{"id":%q,"kind":"file","name":"계약.pdf","asset":%q,"rows":[],"removed":[]}`, uid(30), checksum(latest))
	row := strings.Replace(imageLine(20, original, 30), "]", fmt.Sprintf(`,{"type":"link","file_id":%q,"name":"옛 제목"}]`, uid(11)), 1)
	doc := document(10, 0, row)
	untouched := document(11, 0, line(21, 0, "남아야 할 본문"))
	expect(t, call(h, "POST", changes, withFiles(op(1, folder(1), underFolder(doc), file, untouched), original, latest)), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(1)), other)), 200)
	in := transferRequest{RequestID: uid(78), Destination: other, Entries: []string{uid(101), uid(30)}, Move: true, Preview: true}
	preview := sendTransfer(t, h, in, 200, "")
	if len(preview.IDs) != 3 || preview.Names[uid(101)] != "새 폴더 1 2" || preview.ExternalLinks != 1 {
		t.Fatalf("bad folder preview: %+v", preview)
	}
	expect(t, call(h, "GET", moveToOther+"/assets/"+checksum(original), ""), 404)
	in.Preview, in.Token = false, preview.Token
	result := sendTransfer(t, h, in, 200, "")
	if !reflect.DeepEqual(result, preview) {
		t.Fatalf("preview changed: %+v", result)
	}
	h = serve(t, root)
	if retry := sendTransfer(t, h, in, 200, ""); !reflect.DeepEqual(result, retry) {
		t.Fatal("lost transfer receipt", retry)
	}
	for _, data := range []string{original, latest} {
		if got := expect(t, call(h, "GET", moveToOther+"/assets/"+checksum(data), ""), 200); got != data {
			t.Fatal("bad transferred bytes")
		}
	}
	source := events(t, h, 0).Events
	if len(source) != 2 || strings.Count(source[1].Payload, `"kind":"removed"`) != 3 || strings.Contains(source[1].Payload, other) {
		t.Fatal("source stream leaked destination or lost removal", source)
	}
	// Only the transfer handler may create removals.
	expect(t, call(h, "POST", changes, source[1].Payload), 400)
	stale := op(2, document(10, 1, line(20, 0, "오프라인 수정")))
	expect(t, call(h, "POST", changes, stale), 409)
	got := expect(t, call(h, "GET", prefix+"/entries", ""), 200)
	if strings.Contains(got, uid(10)) || !strings.Contains(got, uid(11)) {
		t.Fatal(got)
	}
	dst, err := readPage(t.Context(), filepath.Join(h.root, other), 1)
	if err != nil || len(dst.Events) != 1 {
		t.Fatal(err, dst)
	}
	payload := dst.Events[0].Payload
	if strings.Contains(payload, uid(20)) || strings.Contains(payload, uid(11)) || strings.Contains(payload, "남아야 할 본문") ||
		!strings.Contains(payload, "문서 11") || !strings.Contains(payload, `"file_id":"`+result.IDs[uid(30)]+`"`) ||
		!strings.Contains(payload, `"parent":"`+result.IDs[uid(101)]+`"`) {
		t.Fatal("destination retained a source identity or lost a link", payload)
	}
	in.Move = false
	sendTransfer(t, h, in, 409, "conflict")
}

func TestTransferReviewInvalidation(t *testing.T) {
	for _, why := range []string{"version", "destination", "link", "child", "comment", "publication", "share", "guest"} {
		t.Run(why, func(t *testing.T) {
			h := serve(t, t.TempDir())
			target := uid(102)
			expect(t, call(h, "POST", changes, op(1, folder(1), underFolder(document(10, 0, line(20, 0, "본문"))))), 200)
			expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(1, folder(2)), other)), 200)
			in := transferRequest{RequestID: uid(60), Destination: other, Parent: &target, Entries: []string{uid(101)}, Move: true, Preview: true}
			in.Token = sendTransfer(t, h, in, 200, "").Token
			in.Preview = false
			code := "conflict"
			switch why {
			case "version":
				expect(t, call(h, "POST", changes, op(2, underFolder(document(10, 1, line(20, 0, "바꿈"))))), 200)
			case "destination":
				update := strings.Replace(folder(2), `"kind"`, fmt.Sprintf(`"base":%q,"kind"`, uid(1)), 1)
				expect(t, call(h, "POST", moveToOther+"/changes", forAlias(op(2, update), other)), 200)
			case "link":
				row := fmt.Sprintf(`{"id":%q,"rank":"8","content":[{"type":"link","file_id":%q}]}`, uid(23), uid(10))
				expect(t, call(h, "POST", changes, op(2, document(12, 0, row))), 200)
				code = "transfer-referenced"
			case "child":
				expect(t, call(h, "POST", changes, op(2, underFolder(folder(3)))), 200)
			case "comment":
				expect(t, call(h, "POST", commentsPath, singleRowQuestion(80, 10, 20, "본문", "검토")), 200)
				code = "transfer-comments"
			case "publication":
				path := prefix + "/publications/" + uid(10)
				webManagement(t, h, path, webCreate(webManagement(t, h, path+"?preview=1", "").Current.Source))
				code = "transfer-published"
			case "share":
				guest := login(t, h, "b", otherToken)
				expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(guest.Email, "viewer")), 200)
				code = "transfer-shared"
			case "guest":
				guest := login(t, h, "b", otherToken)
				expect(t, call(h, "PUT", moveToOther+"/collaborators", shareRequest(guest.Email, "editor")), 200)
				code = "transfer-guest"
			}
			sendTransfer(t, h, in, 409, code)
			if live := expect(t, call(h, "GET", prefix+"/entries", ""), 200); !strings.Contains(live, uid(10)) {
				t.Fatal("removed original", live)
			}
			if destination := expect(t, call(h, "GET", moveToOther+"/entries", ""), 200); strings.Contains(destination, "문서 10") {
				t.Fatal("exposed destination", destination)
			}
			// Copying only the current content leaves all collaboration in place.
			if why == "publication" || why == "comment" || why == "share" || why == "link" {
				in.Move, in.Preview, in.Token = false, true, ""
				in.Token = sendTransfer(t, h, in, 200, "").Token
				in.Preview = false
				created := sendTransfer(t, h, in, 200, "")
				roster := sharingRoster(t, call(h, "GET", moveToOther+"/documents/"+created.IDs[uid(10)]+"/collaborators", ""))
				if len(roster) != 1 || roster[0].Role != "owner" {
					t.Fatal("copied direct grants", roster)
				}
				if live := expect(t, call(h, "GET", prefix+"/entries", ""), 200); !strings.Contains(live, uid(10)) {
					t.Fatal("copy removed original", live)
				}
			}
		})
	}
}

func TestTransferCopyAndMissingAsset(t *testing.T) {
	h := serve(t, t.TempDir())
	const original = "고정 첨부"
	path := "/assets/" + checksum(original)
	expect(t, call(h, "PUT", prefix+path, original), 204)
	doc := document(10, 0, imageLine(20, original, 0))
	expect(t, call(h, "POST", changes, withFiles(op(1, doc), original)), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(seed, other)), 200)
	in := transferRequest{RequestID: uid(70), Destination: other, Entries: []string{uid(10)}, Preview: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	if err := os.Remove(filepath.Join(h.root, ws, "assets", checksum(original))); err != nil {
		t.Fatal(err)
	}
	sendTransfer(t, h, in, 409, "missing-asset")
	expect(t, call(h, "GET", moveToOther+path, ""), 404)
	expect(t, call(h, "PUT", prefix+path, original), 204)
	sendTransfer(t, h, in, 200, "")
	sendTransfer(t, h, in, 200, "")
	if len(events(t, h, 0).Events) != 1 {
		t.Fatal("copy wrote source history")
	}
	if dst, err := readPage(t.Context(), filepath.Join(h.root, other), 1); err != nil || len(dst.Events) != 1 {
		t.Fatal("copy duplicated", err, dst)
	}
}

func TestTransferSourceCommitFailureKeepsBothCopies(t *testing.T) {
	root := t.TempDir()
	h := serve(t, root)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "원본")))), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(seed, other)), 200)
	in := transferRequest{RequestID: uid(77), Destination: other, Entries: []string{uid(10)}, Move: true, Preview: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	db, err := existingDB(t.Context(), filepath.Join(h.root, ws))
	if err != nil {
		t.Fatal(err)
	}
	// A deferred constraint fails exactly at the source commit, after
	// the destination and its response receipt have become durable.
	sqlExec(t, db, `CREATE TABLE keep_source (id TEXT REFERENCES entries(id)
        DEFERRABLE INITIALLY DEFERRED);
        INSERT INTO keep_source SELECT id FROM entries`)
	db.Close()
	got := sendTransfer(t, h, in, 200, "")
	if !got.SourceRetained {
		t.Fatal("partial move reported as complete")
	}
	h = serve(t, root)
	if replay := sendTransfer(t, h, in, 200, ""); !reflect.DeepEqual(got, replay) {
		t.Fatal("partial move retried deletion", replay)
	}
	if len(events(t, h, 0).Events) != 1 {
		t.Fatal("source was retired")
	}
	if dst, err := readPage(t.Context(), filepath.Join(h.root, other), 1); err != nil || len(dst.Events) != 1 {
		t.Fatal(err, dst)
	}
}

func TestTransferScopeAndCursor(t *testing.T) {
	h := serve(t, t.TempDir())
	guest := login(t, h, "b", otherToken)
	expect(t, call(h, "POST", changes, op(1, document(10, 0, line(20, 0, "원본")))), 200)
	in := transferRequest{RequestID: uid(79), Destination: other, Entries: []string{uid(10)}, Preview: true}
	sendTransfer(t, h, in, 409, "transfer-unpublished")
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(seed, other)), 200)
	stale := int64(0)
	in.SourceSeq = &stale
	sendTransfer(t, h, in, 409, "transfer-conflict")
	in.SourceSeq, in.DestinationSeq = nil, &stale
	sendTransfer(t, h, in, 409, "transfer-conflict")
	in.DestinationSeq = nil
	expect(t, call(h, "PUT", collaboratorsPath, shareRequest(guest.Email, "editor")), 200)
	raw, err := json.Marshal(in)
	if err != nil {
		t.Fatal(err)
	}
	expect(t, requestAs(h, otherToken, "POST", prefix+"/transfers", string(raw)), 403)
	in.Destination = ws
	sendTransfer(t, h, in, 400, "invalid")
	in.Destination = other
	in.Entries = append(in.Entries, uid(10))
	sendTransfer(t, h, in, 400, "invalid")
}

func TestTransferVerifiesExistingDestinationBytes(t *testing.T) {
	h := serve(t, t.TempDir())
	data := "old"
	digest := checksum(data)
	for _, path := range []string{prefix, moveToOther} {
		expect(t, call(h, "PUT", path+"/assets/"+digest, data), 204)
	}
	source := withFiles(op(1, document(10, 0, imageLine(20, data, 0))), data)
	expect(t, call(h, "POST", changes, source), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(seed, other)), 200)
	in := transferRequest{RequestID: uid(87), Destination: other, Entries: []string{uid(10)}, Preview: true, Move: true}
	in.Token = sendTransfer(t, h, in, 200, "").Token
	in.Preview = false
	file := filepath.Join(h.root, other, "assets", digest)
	if err := os.WriteFile(file, []byte("bad"), 0600); err != nil {
		t.Fatal(err)
	}
	sendTransfer(t, h, in, 409, "missing-asset")
	if len(events(t, h, 0).Events) != 1 {
		t.Fatal("retired source on damaged destination")
	}
	if err := os.WriteFile(file, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	sendTransfer(t, h, in, 200, "")
}

func TestTransferRejectsPrivateIDsInTeamSpace(t *testing.T) {
	h := serve(t, t.TempDir())
	team := createTeam(t, h)
	sqlExec(t, fixtureDB(t, h), "UPDATE workspaces SET organization_id=? WHERE id=?", team.ID, ws)
	expect(t, call(h, "POST", changes, seed), 200)
	expect(t, call(h, "POST", moveToOther+"/changes", forAlias(seed, other)), 200)
	in := transferRequest{RequestID: uid(90), Destination: other, Entries: []string{uid(12)}, Preview: true, Private: map[string]int64{uid(12): 1}}
	sendTransfer(t, h, in, 403, "read-only")
}
