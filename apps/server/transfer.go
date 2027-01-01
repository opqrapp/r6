package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"net/http"
	"path/filepath"
	"strings"
	"sync"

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

func (s *server) transfer(w http.ResponseWriter, r *http.Request) {
	var request transferRequest
	if !readRequest(w, r, &request) {
		return
	}
	source := r.PathValue("workspace")
	if r.URL.RawQuery != "" || !request.valid(source) {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	// A preview need not block other edits. Rebuild it exclusively at the
	// final comparison, before consuming a grant or writing either stream.
	var gate sync.Locker = &s.workspaceWrites
	if request.Preview {
		gate = s.workspaceWrites.RLocker()
	}
	var p *transferPlan
	err := s.withRepairs(r.Context(), func() error {
		gate.Lock()
		defer gate.Unlock()
		if s.session(w, r) != current(r) {
			return errResponded
		}
		p = &transferPlan{
			User: current(r), Request: request,
			Result: transferResult{Names: map[string]string{}, IDs: map[string]string{}},
		}
		return s.runTransfer(r, p)
	})
	if errors.Is(err, errResponded) {
		return
	}
	if blocked, ok := errors.AsType[transferBlock](err); ok {
		fail(w, http.StatusConflict, blocked.Error())
	} else if errors.Is(err, errConflict) {
		fail(w, http.StatusConflict, "transfer-conflict")
	} else if err != nil {
		fault(w, err)
	} else {
		writeJSON(w, http.StatusOK, p.Result)
	}
}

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

func (s *server) transferAccess(r *http.Request, p *transferPlan) error {
	ctx := r.Context()
	in := p.Request
	for _, pair := range []struct {
		id     string
		target *catalog.Workspace
	}{{r.PathValue("workspace"), &p.Source}, {in.Destination, &p.Destination}} {
		space, err := s.workspace(r, pair.id, true)
		if err != nil {
			return err
		}
		if space.DocumentID != "" || (!space.CanManage && (!space.Inherited || space.Role != "editor")) {
			return errReadOnly
		}
		if !space.Published {
			return transferBlock("transfer-unpublished")
		}
		*pair.target = space
	}
	if len(in.Private) > 0 {
		if err := s.catalog.CheckPersonalOrganization(ctx, p.User, p.Source.OrganizationID); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return errReadOnly
			}
			return err
		}
	}
	return nil
}

func (s *server) runTransfer(r *http.Request, p *transferPlan) error {
	if err := s.transferAccess(r, p); err != nil {
		return err
	}
	ctx, in := r.Context(), p.Request
	var err error
	p.SourceDB, err = existingDB(ctx, filepath.Join(s.root, p.Source.ID))
	if err != nil {
		return err
	}
	defer p.SourceDB.Close()
	p.DestinationDB, err = existingDB(ctx, filepath.Join(s.root, p.Destination.ID))
	if err != nil {
		return err
	}
	defer p.DestinationDB.Close()
	if !in.Preview && in.Approval == "" {
		if done, err := p.receipt(ctx); done || err != nil {
			return err
		}
	}
	if err := s.checkTransfer(ctx, p); err != nil {
		return err
	}
	if !in.Preview && in.Token != p.Result.Token {
		return errConflict
	}
	if p.needsApproval {
		if s.objects != nil && !in.Preview && in.Approval == "" {
			if err := s.requireTransferSources(p); err != nil {
				return err
			}
		}
		if err := s.approveTransfer(ctx, p); err != nil {
			return err
		}
	} else if in.Approval != "" {
		return errInvalid
	}
	if in.Preview || in.Approval != "" {
		return nil
	}
	return s.saveTransfer(r, p)
}

// The membership check must also catch a guest who can edit an entire space.
// Bind the preview to identities and roles, not just to collaborator counts.
func (s *server) checkTransfer(ctx context.Context, p *transferPlan) error {
	source, err := s.catalog.Collaborators(ctx, p.Source.ID, "")
	if err != nil {
		return err
	}
	destination, err := s.catalog.Collaborators(ctx, p.Destination.ID, "")
	if err != nil {
		return err
	}
	p.Result.SourceShared, err = s.catalog.ExternalTeamAccess(ctx, p.Source.ID)
	if err != nil {
		return err
	}
	shared, err := s.catalog.ExternalTeamAccess(ctx, p.Destination.ID)
	if err != nil {
		return err
	}
	if shared {
		return transferBlock("transfer-guest")
	}
	for _, member := range source {
		if member.Role != "owner" && !member.Inherited {
			p.Result.SourceShared = true
			break
		}
	}
	p.needsApproval = !p.Source.CanManage && (p.Source.OrganizationID != p.Destination.OrganizationID ||
		(p.Request.Move && p.Result.SourceShared))
	for _, member := range destination {
		if member.Role != "owner" && !member.Inherited {
			return transferBlock("transfer-guest")
		}
	}
	for _, check := range []struct {
		db  *sql.DB
		seq *int64
	}{{p.SourceDB, p.Request.SourceSeq}, {p.DestinationDB, p.Request.DestinationSeq}} {
		if check.seq == nil {
			continue
		}
		var latest int64
		if err := check.db.QueryRowContext(ctx, "SELECT max(seq) FROM events").Scan(&latest); err != nil {
			return err
		}
		if latest != *check.seq {
			return errConflict
		}
	}
	if p.Request.Move {
		if err := s.prunePublications(ctx, p.SourceDB, p.Source.OrganizationID, false); err != nil {
			return err
		}
	}
	if err := p.build(ctx, s); err != nil {
		return err
	}
	// A new request UUID after approval does not change what was approved.
	in := p.Request
	in.Token, in.Approval, in.RequestID = "", "", ""
	in.SourceSeq, in.DestinationSeq, in.Preview = nil, nil, false
	basis := []any{p.User, p.Source, p.Destination, source, destination, in, p.Result.Names, p.pathVersions}
	for _, id := range p.selected {
		basis = append(basis, id, p.Entries[id].Base)
	}
	raw, err := json.Marshal(basis, json.Deterministic(true))
	if err != nil {
		return err
	}
	p.Result.Token = contentHash(raw)
	// Leave room for an approval ID in AccountHTTP's two-MiB response.
	response, err := json.Marshal(p.Result)
	if err != nil {
		return err
	}
	if len(response) > (2<<20)-256 {
		return errTooLarge
	}
	return nil
}

// Stable IDs keep a preview and its retry aligned without a server-side draft.
func (p *transferPlan) newID(kind, id string) string {
	ns := guuid.NewSHA1(guuid.NameSpaceOID, []byte(p.User+p.Source.ID+p.Destination.ID+p.Request.RequestID))
	return strings.ToUpper(guuid.NewSHA1(ns, []byte(kind+":"+id)).String())
}
