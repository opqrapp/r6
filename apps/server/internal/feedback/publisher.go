package feedback

import (
	"context"
	"errors"
)

// Issue never carries an account identifier or private note text.
type Issue struct {
	Receipt, Message, Category string
	Diagnostics                map[string]string
	PhotoURL, TextURL          string
	PhotoPNG                   []byte `json:",omitzero"`
	PerformanceCSV             []byte `json:",omitzero"`
}

type Publisher interface {
	// Publish must call beforePost immediately before creating the issue
	// and abort if it fails. Attachment preparation must be safe to repeat.
	Publish(ctx context.Context, issue Issue, beforePost func() error) error
	Lookup(context.Context, string) (bool, error)
}

// ErrUncertain means creation may have succeeded. Only Lookup is safe.
var ErrUncertain = errors.New("feedback issue creation uncertain")
