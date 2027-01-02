package feedback

import (
	"bytes"
	"encoding/json/v2"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

const fileRepo = `{"id":1521256285,"full_name":"opqrapp/dotbeam-feedback","private":true,"visibility":"private","has_issues":true,"default_branch":"main"}`

// Run the HTTP boundary against a store that, like Contents, refuses to
// overwrite an existing path without its current SHA.
type fileFixture struct {
	t                   *testing.T
	files               map[string][]byte
	loseReply           string
	repo                string
	checks, posts, hits int
	body                string
}

func (f *fileFixture) RoundTrip(req *http.Request) (*http.Response, error) {
	t := f.t
	if req.URL.Host != "api.github.com" || req.URL.Scheme != "https" {
		t.Fatal("unexpected destination")
	}
	if req.URL.Path == "/app/installations/99/access_tokens" {
		scope, err := io.ReadAll(req.Body)
		if err != nil || string(scope) != `{"repository_ids":[1521256285],"permissions":{"issues":"write","contents":"write"}}` {
			t.Fatal("unexpected token scope")
		}
		return response(201, `{"token":"bound"}`), nil
	}
	if req.Header.Get("Authorization") != "Bearer bound" {
		t.Fatal("missing installation token")
	}
	if req.URL.Path == repositoryPath {
		f.checks++
		return response(200, f.repo), nil
	}
	if req.Method == http.MethodPost && req.URL.Path == repositoryPath+"/issues" {
		f.posts++
		var issue map[string]string
		if err := json.UnmarshalRead(req.Body, &issue); err != nil {
			t.Fatal(err)
		}
		f.body = issue["body"]
		return response(201, "{}"), nil
	}
	path, ok := strings.CutPrefix(req.URL.Path, repositoryPath+"/contents/")
	if !ok || f.checks == 0 {
		t.Fatal("unchecked upload")
	}
	if req.Method == http.MethodGet {
		if req.URL.RawQuery != "ref=main" || req.Header.Get("Accept") != "application/vnd.github.raw+json" {
			t.Fatal("incorrect retry verification")
		}
		f.hits++
		return response(200, string(f.files[path])), nil
	}
	if req.Method != http.MethodPut {
		t.Fatal(req.Method)
	}
	var file struct {
		Message string `json:"message"`
		Content []byte `json:"content"`
		Branch  string `json:"branch"`
	}
	if err := json.UnmarshalRead(req.Body, &file, json.RejectUnknownMembers(true)); err != nil || file.Branch != "main" || !strings.Contains(file.Message, path) {
		t.Fatal("unexpected file payload", err)
	}
	if _, ok := f.files[path]; ok {
		return response(422, "{}"), nil
	}
	f.files[path] = file.Content
	if strings.HasSuffix(path, f.loseReply) && f.loseReply != "" {
		f.loseReply = ""
		return nil, io.ErrUnexpectedEOF
	}
	return response(201, fmt.Sprintf(`{"content":{"path":%q,"size":%d}}`, path, len(file.Content))), nil
}

func TestGitHubAttachmentRecovery(t *testing.T) {
	for _, env := range []Environment{Dev, Beta, Prod} {
		t.Run(string(env), func(t *testing.T) {
			g, _ := testGitHub(t)
			g.env = env
			f := &fileFixture{t: t, repo: fileRepo, files: map[string][]byte{}, loseReply: performanceFile}
			g.client.Transport = f
			dir, ctx, now := t.TempDir(), t.Context(), time.Now()
			b := openTest(t, dir, false)
			r := sample(t)
			r.GitHubPhoto = true
			r.Diagnostics["history"] = "30s"
			r.Performance = samplePerformance()
			receipt, err := b.Submit(ctx, "owner", r, now)
			if err != nil {
				t.Fatal(err)
			}
			origin := ""
			if env != Dev {
				origin = "https://r6-" + string(env) + ".exe.xyz"
			}
			if err := b.deliver(ctx, g, origin, now); err != nil || f.posts != 0 || len(f.files) != 2 {
				t.Fatal("partial upload emitted issue", err)
			}
			if err := b.Close(); err != nil {
				t.Fatal(err)
			}
			b = openTest(t, dir, false)
			if err := b.deliver(ctx, g, origin, now.Add(6*time.Minute)); err != nil {
				t.Fatal(err)
			}
			prefix := "attachments/" + string(env) + "/" + receipt + "/"
			csv, err := performanceCSV(r.Performance, "30s")
			if err != nil || f.hits != 2 || f.posts != 1 || len(f.files) != 2 || !bytes.Equal(f.files[prefix+screenshot], r.Photo) ||
				!bytes.Equal(f.files[prefix+performanceFile], csv) {
				t.Fatal("lost or duplicated data")
			}
			if !strings.Contains(f.body, "![닷빔 창 캡처](../blob/main/"+prefix+"screenshot.png?raw=true)") ||
				!strings.Contains(f.body, "(../blob/main/"+prefix+"performance-30s.csv)") ||
				strings.Contains(f.body, r.Text) || strings.Contains(f.body, "/photo") ||
				strings.Contains(f.body, "/feedback-files/") != (env != Dev) {
				t.Fatal("incorrect attachment visibility")
			}
		})
	}
}

func TestGitHubFileRefusesConflict(t *testing.T) {
	const receipt = "FB-0123456789ABCDEFABCD"
	path := "attachments/beta/" + receipt + "/screenshot.png"
	g, _ := testGitHub(t)
	original := []byte("different")
	f := &fileFixture{t: t, repo: fileRepo, files: map[string][]byte{path: original}}
	g.client.Transport = f
	i := Issue{Receipt: receipt, Message: "test", PhotoPNG: sample(t).Photo}
	stop := errors.New("not ready")
	calls := 0
	before := func() error { calls++; return stop }
	if err := g.Publish(t.Context(), i, before); err == nil || calls != 0 || f.posts != 0 || !bytes.Equal(f.files[path], original) {
		t.Fatal("overwrite permitted")
	}
	delete(f.files, path)
	f.repo = strings.Replace(fileRepo, `"main"`, `"other"`, 1)
	if err := g.Publish(t.Context(), i, before); err == nil || len(f.files) > 0 || calls != 0 {
		t.Fatal("uploaded to unchecked branch")
	}
	f.repo = fileRepo
	if err := g.Publish(t.Context(), i, before); !errors.Is(err, stop) || f.posts != 0 || calls != 1 {
		t.Fatal("ignored pre-POST failure", err)
	}
	i.Receipt = "FB-../../something"
	if err := g.Publish(t.Context(), i, before); !errors.Is(err, ErrInvalid) || len(f.files) != 1 {
		t.Fatal("invalid path accepted")
	}
}
