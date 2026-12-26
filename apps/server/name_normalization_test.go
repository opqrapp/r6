package main

import (
	"encoding/json/v2"
	"fmt"
	"strings"
	"testing"

	"r6/server/internal/catalog"
)

func TestOrganizationCanonicalNameWithLongCombiningSequences(t *testing.T) {
	h := serve(t, t.TempDir())
	create := func(name string, status int) string {
		t.Helper()
		return expect(t, call(h, "POST", organizationsPath, fmt.Sprintf(`{"name":%q}`, name)), status)
	}
	const joiner = "\u034f"
	marks := strings.Repeat("\u0301", 31)
	boundary := "z" + strings.Repeat("\u0300", 89) + "A"
	for _, tc := range []struct{ input, want string }{
		{boundary, boundary},
		{"c" + marks + "\u0327", "ḉ" + strings.Repeat("\u0301", 30)},
		{"x" + marks + joiner + marks, "x" + marks + joiner + marks},
		{"x" + marks + marks, "x" + marks + marks},
	} {
		var created catalog.Organization
		if err := json.Unmarshal([]byte(create(tc.input, 200)), &created); err != nil || created.Name != tc.want {
			t.Errorf("created %q, want %q: %v", created.Name, tc.want, err)
		}
		create(tc.want, 409)
	}
	create(boundary+"B", 400)
}

func TestSharedDocumentCanonicalNameWithLongCombiningSequence(t *testing.T) {
	h := serve(t, t.TempDir())
	editor := login(t, h, "b", otherToken)
	marks := strings.Repeat("\u0301", 31)
	raw := "x" + marks + "\u0327"
	want := "x\u0327" + marks
	named := func(id, row, base int, title string) string {
		return strings.Replace(document(id, base, rankedLine(row, "8")), fmt.Sprintf("문서 %d", id), title, 1)
	}
	expect(t, call(h, "POST", changes, op(1, named(10, 20, 0, raw))), 200)
	expect(t, call(h, "POST", changes, op(2, named(11, 21, 0, want))), 409)
	expect(t, call(h, "PUT", documentCollaborators(10), shareRequest(editor.Email, "editor")), 200)
	guest := guestWorkspace(t, h, otherToken)
	if guest.Name != want {
		t.Fatalf("got %q, want %q", guest.Name, want)
	}
	alias := spaces + "/" + guest.ID + "/changes"
	edit := forAlias(op(3, named(10, 20, 1, want)), guest.ID)
	expect(t, requestAs(h, otherToken, "POST", alias, edit), 200)
}
