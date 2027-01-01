package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"net/http"
	"os"
	"path/filepath"

	"r6/server/internal/catalog"
	"r6/server/internal/privatetabs"
)

// An invalid base64 value keeps older readers from installing a partial file.
// Replace only this string's contents. Clients compare the exact archive digest
// after losing a receipt, including the order and whitespace of unrelated fields.
const privateMarker = "@private-v1"

type privateBody struct {
	start, end int
}

func (b *privateBody) UnmarshalJSONFrom(d *jsontext.Decoder) error {
	v, err := d.ReadValue()
	if err != nil {
		return err
	}
	if v.Kind() != '"' || bytes.ContainsRune(v, '\\') {
		return errInvalid
	}
	b.end = int(d.InputOffset()) - 1
	b.start = b.end - len(v) + 2
	return nil
}

type privateFile struct {
	Asset asset       `json:"asset"`
	Bytes privateBody `json:"bytes"`
}

// Reject tiny invalid entries as they arrive. A 64 MiB array of nulls
// must not expand into millions of privateFile values.
func (f *privateFile) UnmarshalJSONFrom(d *jsontext.Decoder) error {
	type fields privateFile
	if err := json.UnmarshalDecode(d, (*fields)(f)); err != nil {
		return err
	}
	if f.Bytes.start <= 0 || f.Bytes.end < f.Bytes.start || !hash.MatchString(f.Asset.Hash) ||
		f.Asset.Size == nil || *f.Asset.Size < 0 || *f.Asset.Size > privatetabs.MaxBytes {
		return errInvalid
	}
	return nil
}

func privateFiles(raw []byte) ([]privateFile, error) {
	if jsontext.Value(raw).Kind() != '{' {
		return nil, nil
	}
	var archive struct {
		Files []privateFile `json:"files"`
	}
	if err := json.Unmarshal(raw, &archive); err != nil {
		// The original endpoint also accepts opaque, non-JSON snapshots.
		if !jsontext.Value(raw).IsValid() {
			return nil, nil
		}
		return nil, errInvalid
	}
	if len(archive.Files) > maxRows {
		return nil, errTooLarge
	}
	return archive.Files, nil
}

func (f privateFile) body(raw []byte) []byte { return raw[f.Bytes.start:f.Bytes.end] }

func (f privateFile) external(raw []byte) bool { return string(f.body(raw)) == privateMarker }

type privateLayout uint8

const (
	originalBytes privateLayout = iota
	inlineBytes
	storedBytes
)

// All three layouts share the same JSON outside the file bodies. Count a
// compact tab by its original bytes, independent of the legacy Base64 wire format.
func privateArchiveSize(raw []byte, files []privateFile, layout privateLayout) (int, error) {
	size := len(raw)
	for _, f := range files {
		size -= len(f.body(raw))
	}
	if size < 0 || size > privatetabs.MaxBytes {
		return 0, errTooLarge
	}
	for _, f := range files {
		n := int(*f.Asset.Size)
		switch layout {
		case originalBytes:
		case inlineBytes:
			n = base64.StdEncoding.EncodedLen(n)
		case storedBytes:
			n = len(privateMarker)
		default:
			return 0, errInvalid
		}
		if n > privatetabs.MaxBytes-size {
			return 0, errTooLarge
		}
		size += n
	}
	return size, nil
}

func rewritePrivate(raw []byte, files []privateFile, replace func(asset, []byte) ([]byte, error)) ([]byte, error) {
	var out []byte
	offset := 0
	for _, f := range files {
		body, err := replace(f.Asset, f.body(raw))
		if err != nil {
			return nil, err
		}
		if body == nil {
			continue
		}
		if len(raw[offset:f.Bytes.start])+len(body) > privatetabs.MaxBytes-len(out) {
			return nil, errTooLarge
		}
		out = append(out, raw[offset:f.Bytes.start]...)
		out = append(out, body...)
		offset = f.Bytes.end
	}
	if offset == 0 {
		return raw, nil
	}
	if len(raw[offset:]) > privatetabs.MaxBytes-len(out) {
		return nil, errTooLarge
	}
	return append(out, raw[offset:]...), nil
}

// Used by offline migration. Existing references are never treated as uploads.
func splitPrivateArchive(raw []byte, put func(asset, []byte) error) ([]byte, error) {
	files, err := privateFiles(raw)
	if err != nil {
		return nil, err
	}
	return separatePrivate(raw, files, false, put)
}

func separatePrivate(raw []byte, files []privateFile, compact bool, put func(asset, []byte) error) ([]byte, error) {
	if _, err := privateArchiveSize(raw, files, originalBytes); err != nil {
		return nil, err
	}
	if _, err := privateArchiveSize(raw, files, storedBytes); err != nil {
		return nil, err
	}
	return rewritePrivate(raw, files, func(a asset, encoded []byte) ([]byte, error) {
		if string(encoded) == privateMarker {
			return nil, nil
		}
		var data []byte
		if len(encoded) > 0 || !compact {
			if len(encoded) != base64.StdEncoding.EncodedLen(int(*a.Size)) {
				return nil, errInvalid
			}
			data = make([]byte, base64.StdEncoding.DecodedLen(len(encoded)))
			n, err := base64.StdEncoding.Strict().Decode(data, encoded)
			if err != nil || int64(n) != *a.Size || contentHash(data[:n]) != a.Hash {
				return nil, errInvalid
			}
			data = data[:n]
		}
		if err := put(a, data); err != nil {
			return nil, err
		}
		return []byte(privateMarker), nil
	})
}

func (s *server) storePrivateArchive(w http.ResponseWriter, r *http.Request, ws catalog.Workspace, scope string, raw []byte, compact bool) ([]byte, error) {
	if s.objects == nil && !bytes.Contains(raw, []byte(privateMarker)) {
		return raw, nil
	}
	files, err := privateFiles(raw)
	if err != nil {
		return nil, err
	}
	for _, f := range files {
		if f.external(raw) {
			return nil, errInvalid
		}
	}
	if s.objects == nil {
		return raw, nil
	}
	dir := filepath.Join(s.root, ws.SourceID)
	return separatePrivate(raw, files, compact, func(a asset, data []byte) error {
		key, path := privateAssetPaths(dir, scope, a.Hash)
		if f, err := openVerified(path, *a.Size); err == nil {
			return f.Close()
		} else if !errors.Is(err, os.ErrNotExist) && !errors.Is(err, errMissing) {
			return err
		}
		// A client-supplied hash alone is never authority to import an R2 object.
		if data == nil {
			return s.requireTabFile(r, ws, scope, a)
		}
		return s.storePrivateFile(w, r, ws, key, path, *a.Size, bytes.NewReader(data))
	})
}

func (s *server) expandPrivateArchive(ctx context.Context, dir, scope string, raw []byte, compact bool) ([]byte, error) {
	if !bytes.Contains(raw, []byte(privateMarker)) {
		return raw, nil
	}
	files, err := privateFiles(raw)
	if err != nil {
		return nil, err
	}
	if !compact {
		if _, err := privateArchiveSize(raw, files, inlineBytes); err != nil {
			return nil, err
		}
	}
	return s.renderPrivate(ctx, dir, scope, raw, files, compact)
}

func (s *server) renderPrivate(ctx context.Context, dir, scope string, raw []byte, files []privateFile, compact bool) ([]byte, error) {
	return rewritePrivate(raw, files, func(a asset, encoded []byte) ([]byte, error) {
		if string(encoded) != privateMarker {
			return nil, nil
		}
		if compact {
			return []byte{}, nil
		}
		data, err := s.readPrivateFile(ctx, dir, scope, a)
		if err != nil {
			return nil, err
		}
		return base64.StdEncoding.AppendEncode([]byte{}, data), nil
	})
}

func (s *server) readPrivateFile(ctx context.Context, dir, scope string, a asset) ([]byte, error) {
	path, err := s.privateFilePath(ctx, dir, scope, a)
	if err != nil {
		return nil, err
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if int64(len(data)) != *a.Size || contentHash(data) != a.Hash {
		return nil, errMissing
	}
	return data, nil
}
