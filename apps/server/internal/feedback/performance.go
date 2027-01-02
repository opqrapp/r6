package feedback

import (
	"bytes"
	"encoding/json/v2"
	"fmt"
	"math"
	"strings"
)

// A zero measurement is valid, but missing or null measurements are not.
type performanceInterval struct {
	EndMS          *uint64  `json:"endMs"`
	CPUPercent     *float64 `json:"cpuPercent"`
	FootprintBytes *uint64  `json:"footprintBytes"`
	ResidentBytes  *uint64  `json:"residentBytes"`
	HeapBytes      *uint64  `json:"heapBytes"`
	EditorBytes    *uint64  `json:"editorBytes"`
	SentBytes      *uint64  `json:"sentBytes"`
	ReceivedBytes  *uint64  `json:"receivedBytes"`
}

func performanceCSV(raw, history string) ([]byte, error) {
	if raw == "" {
		return nil, nil
	}
	if len(raw) > 4096 || strings.TrimSpace(history) == "" {
		return nil, ErrInvalid
	}
	var rows []performanceInterval
	if err := json.Unmarshal([]byte(raw), &rows, json.RejectUnknownMembers(true)); err != nil || len(rows) != 6 {
		return nil, ErrInvalid
	}
	var csv bytes.Buffer
	csv.WriteString("endMs,cpuPercent,footprintBytes,residentBytes,heapBytes,editorBytes,sentBytes,receivedBytes\n")
	var previous uint64
	for i, row := range rows {
		if row.EndMS == nil || row.CPUPercent == nil || math.Signbit(*row.CPUPercent) ||
			row.FootprintBytes == nil || row.ResidentBytes == nil || row.HeapBytes == nil ||
			row.EditorBytes == nil || row.SentBytes == nil || row.ReceivedBytes == nil {
			return nil, ErrInvalid
		}
		expected := uint64(i+1) * 5000
		end := *row.EndMS
		if end < expected-1000 || end > expected+1000 || end < previous+4000 || end > previous+6000 {
			return nil, ErrInvalid
		}
		previous = end
		fmt.Fprintf(&csv, "%d,%g,%d,%d,%d,%d,%d,%d\n", end, *row.CPUPercent,
			*row.FootprintBytes, *row.ResidentBytes, *row.HeapBytes, *row.EditorBytes,
			*row.SentBytes, *row.ReceivedBytes)
	}
	return csv.Bytes(), nil
}
