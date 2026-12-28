package main

import (
	"encoding/json/v2"
	"strings"

	guuid "github.com/google/uuid"
)

func newAgentID() (string, error) {
	id, err := guuid.NewRandom()
	if err != nil {
		return "", err
	}
	return strings.ToUpper(id.String()), nil
}

// One LF per row and a leading tab per level. Never guess missing parents.
func agentDocumentRows(text string) ([]row, error) {
	const limit = 2048
	if strings.Count(text, "\n") >= limit {
		return nil, errTooLarge
	}
	var out []row
	var path []string
	for line := range strings.SplitSeq(text, "\n") {
		body := strings.TrimLeft(line, "\t")
		depth := len(line) - len(body)
		if depth > len(path) {
			return nil, errInvalid
		}
		var r row
		if depth > 0 {
			parent := path[depth-1]
			r.Parent = &parent
		}
		id, err := newAgentID()
		if err != nil {
			return nil, err
		}
		r.ID = id
		r.Rank, err = json.Marshal(legacyRank(int64(len(out))))
		if err != nil {
			return nil, err
		}
		r.Content, err = agentPlainContent(body)
		if err != nil {
			return nil, err
		}
		path = append(path[:depth], id)
		out = append(out, r)
	}
	return out, nil
}
