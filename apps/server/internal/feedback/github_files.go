package feedback

import (
	"bytes"
	"context"
	"encoding/json/v2"
	"errors"
	"io"
	"net/http"
	"strings"
)

const (
	screenshot      = "screenshot.png"
	performanceFile = "performance-30s.csv"
)

func (i Issue) hasFiles() bool { return len(i.PhotoPNG) > 0 || len(i.PerformanceCSV) > 0 }

func validAttachmentReceipt(receipt string) bool {
	s, ok := strings.CutPrefix(receipt, "FB-")
	return ok && len(s) == 20 && strings.Trim(s, "0123456789ABCDEF") == ""
}

func attachmentDir(env Environment, receipt string) string {
	return "attachments/" + string(env) + "/" + receipt + "/"
}

// File paths are server-owned. A retry after a crash can reuse a file only
// when the repository contains exactly the same bytes. Never pass an update SHA.
func (g *githubPublisher) sendFiles(ctx context.Context, token string, issue Issue) error {
	if !validAttachmentReceipt(issue.Receipt) || !g.env.valid() {
		return ErrInvalid
	}
	dir := attachmentDir(g.env, issue.Receipt)
	for _, file := range []struct {
		name string
		data []byte
	}{
		{screenshot, issue.PhotoPNG}, {performanceFile, issue.PerformanceCSV},
	} {
		if len(file.data) == 0 {
			continue
		}
		if err := g.putFile(ctx, token, dir+file.name, file.data); err != nil {
			return err
		}
	}
	return nil
}

func (g *githubPublisher) putFile(ctx context.Context, token, path string, data []byte) error {
	payload, err := json.Marshal(struct {
		Message string `json:"message"`
		Content []byte `json:"content"`
		Branch  string `json:"branch"`
	}{"chore: 피드백 첨부 저장 " + path, data, "main"})
	if err != nil {
		return err
	}
	endpoint := repositoryPath + "/contents/" + path
	resp, err := g.request(ctx, http.MethodPut, endpoint, token, payload)
	if err != nil {
		return err
	}
	if resp.StatusCode == http.StatusConflict || resp.StatusCode == http.StatusUnprocessableEntity {
		resp.Body.Close()
		return g.verifyFile(ctx, token, endpoint, data)
	}
	var result struct {
		Content struct {
			Path string `json:"path"`
			Size int    `json:"size"`
		} `json:"content"`
	}
	if err := readGitHub(resp, http.StatusCreated, 256<<10, &result); err != nil {
		return err
	}
	if result.Content.Path != path || result.Content.Size != len(data) {
		return errors.New("unconfirmed GitHub attachment")
	}
	return nil
}

func (g *githubPublisher) verifyFile(ctx context.Context, token, endpoint string, expected []byte) error {
	resp, err := g.request(ctx, http.MethodGet, endpoint+"?ref=main", token, nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return errors.New("cannot verify GitHub attachment")
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, int64(len(expected))+1))
	if err != nil || !bytes.Equal(expected, data) {
		return errors.New("GitHub attachment conflict")
	}
	return nil
}
