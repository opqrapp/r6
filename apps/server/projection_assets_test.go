package main

import (
	"fmt"
	"strings"
	"testing"
)

func withFiles(raw string, contents ...string) string {
	var manifest []string
	for _, data := range contents {
		manifest = append(manifest, fmt.Sprintf(`{"hash":%q,"size":%d,"format":"image/png"}`, checksum(data), len(data)))
	}
	return strings.Replace(raw, `"assets":[]`, `"assets":[`+strings.Join(manifest, ",")+`]`, 1)
}

func imageLine(row int, data string, linked int) string {
	link := ""
	if linked != 0 {
		link = fmt.Sprintf(`,{"type":"link","file_id":%q,"name":"참조"}`, uid(linked))
	}
	return fmt.Sprintf(`{"id":%q,"rank":"8","content":[{"type":"image","asset_id":%q,"width":100}%s]}`,
		uid(row), checksum(data), link)
}

func TestProjectedPageLink(t *testing.T) {
	h := serve(t, t.TempDir())
	b := login(t, h, "b", otherToken)
	initial := op(1, folder(1), document(10, 0, rankedLine(20, "8")))
	expect(t, call(h, "POST", changes, initial), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	guest := guestWorkspace(t, h, otherToken)

	source := func(target int) string {
		row := fmt.Sprintf(`{"id":%q,"rank":"8","content":[{"type":"link","file_id":%q}]}`, uid(20), uid(target))
		return document(10, 1, row)
	}
	expect(t, call(h, "POST", changes, op(2, source(101))), 400) // folder
	expect(t, call(h, "POST", changes, op(2, source(11))), 400)  // missing page
	target := document(11, 0, line(21, 0, "비공개 본문"))
	expect(t, call(h, "POST", changes, op(2, source(11), target)), 200)

	projected := projectedPage(t, h, otherToken, guest.ID, 1).Events
	if len(projected) != 1 || !strings.Contains(projected[0].Payload, uid(11)) ||
		strings.Contains(projected[0].Payload, "문서 11") || strings.Contains(projected[0].Payload, "비공개 본문") {
		t.Fatalf("guest must receive only the inline page reference: %+v", projected)
	}
}

func TestProjectionAssetAndLinkBoundaries(t *testing.T) {
	h := serve(t, t.TempDir())
	a := login(t, h, "a", testToken)
	b := login(t, h, "b", otherToken)
	c := login(t, h, "c", thirdToken)
	const (
		shared     = "visible inline attachment"
		hidden     = "file which should remain inaccessible"
		changed    = "changed inline image"
		otherImage = "private sibling image"
		incoming   = "from document editor"
	)
	for _, raw := range []string{shared, hidden, changed, otherImage} {
		expect(t, call(h, "PUT", prefix+"/assets/"+checksum(raw), raw), 204)
	}
	file := func(id int, name string) string {
		return fmt.Sprintf(`{"id":%q,"kind":"file","name":%q,"asset":%q,"rows":[],"removed":[]}`,
			uid(id), name, checksum(hidden))
	}
	initial := op(1, file(40, "회사 기밀"), file(41, "다른 파일"), document(10, 0, imageLine(20, shared, 40)),
		document(11, 0, imageLine(21, hidden, 0)))
	expect(t, call(h, "POST", changes, withFiles(initial, shared, hidden)), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "editor")), 200)
	guest := guestWorkspace(t, h, otherToken)
	base := spaces + "/" + guest.ID
	first := projectedPage(t, h, otherToken, guest.ID, 0).Events[0].Payload
	if !strings.Contains(first, uid(40)) || !strings.Contains(first, checksum(shared)) ||
		strings.Contains(first, checksum(hidden)) || strings.Contains(first, uid(41)) || strings.Contains(first, "기밀") {
		t.Fatal(first)
	}
	for _, method := range []string{"GET", "HEAD"} {
		expect(t, requestAs(h, otherToken, method, base+"/assets/"+checksum(hidden), ""), 404)
		expect(t, requestAs(h, otherToken, method, prefix+"/assets/"+checksum(shared), ""), 404)
		expect(t, requestAs(h, otherToken, method, base+"/assets/"+checksum(shared), ""), 200)
	}
	write := func(op string, status int) {
		t.Helper()
		expect(t, requestAs(h, otherToken, "POST", base+"/changes", forAlias(op, guest.ID)), status)
	}
	// A known entry ID or content hash alone must not grant access.
	write(withFiles(op(2, document(10, 1, imageLine(20, hidden, 0))), hidden), 403)
	write(withFiles(op(2, document(10, 1, imageLine(20, shared, 41))), shared), 403)
	expect(t, requestAs(h, otherToken, "GET", base+"/assets/"+checksum(hidden), ""), 404)
	mixed := op(2, document(10, 1, imageLine(20, changed, 40)), document(11, 1, imageLine(21, otherImage, 0)))
	expect(t, call(h, "POST", changes, withFiles(mixed, changed, otherImage)), 200)
	second := projectedPage(t, h, otherToken, guest.ID, 1).Events[0].Payload
	if !strings.Contains(second, checksum(changed)) || strings.Contains(second, checksum(otherImage)) {
		t.Fatal(second)
	}
	expect(t, requestAs(h, otherToken, "GET", base+"/assets/"+checksum(otherImage), ""), 404)
	for _, data := range []string{shared, changed} {
		if got := expect(t, requestAs(h, otherToken, "GET", base+"/assets/"+checksum(data), ""), 200); got != data {
			t.Fatal("missing historical inline attachment")
		}
	}
	upload := base + "/assets/" + checksum(incoming)
	expect(t, requestAs(h, otherToken, "PUT", upload, "invalid"), 400)
	expect(t, requestAs(h, otherToken, "GET", upload, ""), 404)
	expect(t, requestAs(h, otherToken, "PUT", upload, incoming), 204)
	// The owner removes a link while the guest edits the same row. Only
	// someone who already saw the link may preserve it during a merge.
	removed := withFiles(op(3, document(10, 2, imageLine(20, changed, 0))), changed)
	expect(t, call(h, "POST", changes, removed), 200)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(c.Email, "editor")), 200)
	late := guestWorkspace(t, h, thirdToken)
	unknown := withFiles(op(4, document(10, 3, imageLine(20, changed, 40))), changed)
	expect(t, requestAs(h, thirdToken, "POST", spaces+"/"+late.ID+"/changes", forAlias(unknown, late.ID)), 403)
	body := withFiles(op(4, document(10, 3, imageLine(22, incoming, 40), 20)), incoming)
	write(body, 200)
	expect(t, requestAs(h, otherToken, "HEAD", base+"/assets/"+checksum(hidden), ""), 404)
	if got := expect(t, call(h, "GET", prefix+"/assets/"+checksum(incoming), ""), 200); got != incoming {
		t.Fatal("owner did not receive the new attachment")
	}
	check := func() {
		t.Helper()
		used, err := h.countBytes(t.Context(), a.PersonalOrganizationID)
		if err != nil || h.quota.usage[a.PersonalOrganizationID].used != used {
			t.Fatal("mismatched snapshot or submission quota", used, err)
		}
	}
	check()
	expect(t, call(h, "DELETE", documentCollaborators(10)+"/"+b.UserID, ""), 200)
	check()
	expect(t, requestAs(h, otherToken, "GET", upload, ""), 404)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(b.Email, "viewer")), 200)
	next := guestWorkspace(t, h, otherToken)
	nextBase := spaces + "/" + next.ID + "/assets/"
	for _, secret := range []string{hidden, otherImage, shared, changed} {
		expect(t, requestAs(h, otherToken, "HEAD", nextBase+checksum(secret), ""), 404)
	}
	expect(t, requestAs(h, otherToken, "HEAD", nextBase+checksum(incoming), ""), 200)
	expect(t, requestAs(h, otherToken, "PUT", nextBase+checksum(hidden), hidden), 403)
	check()
}
