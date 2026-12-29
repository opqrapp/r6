package main

import (
	"database/sql"
	"strings"

	guuid "github.com/google/uuid"

	"r6/server/internal/catalog"
)

type transferRequest struct {
	RequestID      string           `json:"requestID"`
	Destination    string           `json:"destination"`
	Parent         *string          `json:"parent,omitzero"`
	Entries        []string         `json:"entries"`
	Move           bool             `json:"move"`
	Preview        bool             `json:"preview"`
	Token          string           `json:"token,omitzero"`
	Private        map[string]int64 `json:"private,omitzero"`
	Approval       string           `json:"approval,omitzero"`
	SourceSeq      *int64           `json:"sourceSeq,omitzero"`
	DestinationSeq *int64           `json:"destinationSeq,omitzero"`
}

type transferResult struct {
	Token          string            `json:"token"`
	Names          map[string]string `json:"names"`
	IDs            map[string]string `json:"ids"`
	ExternalLinks  int               `json:"externalLinks"`
	SourceShared   bool              `json:"sourceShared"`
	SourceRetained bool              `json:"sourceRetained"`
	Approval       string            `json:"approval,omitzero"`
	ApprovalID     string            `json:"approvalID,omitzero"`
}

type transferPlan struct {
	User                    string
	Source, Destination     catalog.Workspace
	Request                 transferRequest
	Result                  transferResult
	SourceDB, DestinationDB *sql.DB
	Entries                 map[string]change
	PrivateAssets           map[string][]byte
	PrivateFormats          map[string]string
	needsApproval           bool
	selected                []string
	pathVersions            map[string]*string
	incoming                operation
	outgoing                operation
}

type transferBlock string

func (e transferBlock) Error() string { return string(e) }

func (in transferRequest) valid(source string) bool {
	if !uuid.MatchString(in.RequestID) || !uuid.MatchString(in.Destination) ||
		source == in.Destination || !validID(in.Parent) || len(in.Entries) == 0 ||
		(in.Approval != "" && in.Approval != "request") ||
		(in.Preview && (in.Token != "" || in.Approval != "")) ||
		(!in.Preview && !hash.MatchString(in.Token)) {
		return false
	}
	seen := make(map[string]bool)
	for _, id := range in.Entries {
		if !uuid.MatchString(id) || seen[id] {
			return false
		}
		seen[id] = true
	}
	for id, version := range in.Private {
		if !seen[id] || version <= 0 {
			return false
		}
	}
	return true
}

// Stable IDs keep a preview and its retry aligned without a server-side draft.
func (p *transferPlan) newID(kind, id string) string {
	ns := guuid.NewSHA1(guuid.NameSpaceOID, []byte(p.User+p.Source.ID+p.Destination.ID+p.Request.RequestID))
	return strings.ToUpper(guuid.NewSHA1(ns, []byte(kind+":"+id)).String())
}
