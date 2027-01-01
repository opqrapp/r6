package main

import (
	"bytes"
	"context"
	"strings"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

// A completed PUT does not authorize an edit. Re-read the pending proposal
// and check the exact operation before consuming it in a fresh transaction.
type agentUpload struct {
	source, organization string
	proposal             comments.Proposal
	assets               []asset
	files                map[string]string
}

func (*agentUpload) Error() string { return "pending agent file upload" }

func (u *agentUpload) matches(ws catalog.Workspace, p comments.Proposal) bool {
	return ws.SourceID == u.source && ws.OrganizationID == u.organization && u.proposal.Run == p.Run &&
		u.proposal.Base == p.Base && bytes.Equal(u.proposal.Data, p.Data)
}

func (u *agentUpload) upload(ctx context.Context, s *server) error {
	for _, item := range u.assets {
		text, ok := u.files[item.Hash]
		if !ok {
			continue
		}
		if int64(len(text)) != *item.Size || contentHash([]byte(text)) != item.Hash {
			return errInvalid
		}
		if err := s.objects.Put(ctx, workspaceKey(u.source, item.Hash), strings.NewReader(text), *item.Size, item.Hash); err != nil {
			return errObjectUnavailable
		}
	}
	return nil
}
