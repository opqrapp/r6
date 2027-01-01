// Package r2store stores immutable attachments in a private Cloudflare R2 bucket.
package r2store

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/aws-sdk-go-v2/service/s3/types"
	"github.com/aws/smithy-go/logging"
)

const (
	MaxConcurrentTransfers = 8
	maxSize                = 128 << 20
	timeout                = 90 * time.Second
	uuid                   = `[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}`
)

var (
	idPattern     = regexp.MustCompile(`^[0-9a-f]{32}$`)
	bucketPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$`)
	digestPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)
	keyPattern    = regexp.MustCompile(`^(assets/` + uuid + `|private/` + uuid + `/[0-9a-f]{64})/[0-9a-f]{64}$`)
	errInvalid    = errors.New("invalid R2 attachment")
	errTransfer   = errors.New("R2 attachment transfer failed")
)

type Store struct {
	bucket    string
	client    *s3.Client
	transport http.RoundTripper
	slots     chan struct{}
	report    func(method string, sent, received int64, elapsed time.Duration, failed bool)
}

func Open(report func(method string, sent, received int64, elapsed time.Duration, failed bool)) (*Store, error) {
	account := os.Getenv("R6_ASSET_R2_ACCOUNT_ID")
	bucket := os.Getenv("R6_ASSET_R2_BUCKET")
	access := os.Getenv("R6_ASSET_R2_ACCESS_KEY_ID")
	secret := os.Getenv("R6_ASSET_R2_SECRET_ACCESS_KEY")
	if account == "" && bucket == "" && access == "" && secret == "" {
		return nil, nil
	}
	if !idPattern.MatchString(account) || !idPattern.MatchString(access) || !digestPattern.MatchString(secret) ||
		!bucketPattern.MatchString(bucket) || bucket == "r6-beta-backups" || bucket == "r6-prod-backups" ||
		bucket == os.Getenv("R2_BACKUP_BUCKET") {
		return nil, errors.New("invalid or incomplete R6_ASSET_R2 settings")
	}

	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.DisableCompression = true
	transport.ResponseHeaderTimeout = 15 * time.Second
	client := s3.New(s3.Options{
		BaseEndpoint:               aws.String("https://" + account + ".r2.cloudflarestorage.com"),
		Region:                     "auto",
		UsePathStyle:               true,
		Credentials:                credentials.NewStaticCredentialsProvider(access, secret, ""),
		RequestChecksumCalculation: aws.RequestChecksumCalculationWhenRequired,
		ResponseChecksumValidation: aws.ResponseChecksumValidationWhenRequired,
		RetryMaxAttempts:           3,
		Logger:                     logging.Nop{},
	})
	return &Store{bucket: bucket, client: client, transport: transport, slots: make(chan struct{}, MaxConcurrentTransfers), report: report}, nil
}

func valid(key string, size int64, digest string) bool {
	return size >= 0 && size <= maxSize && keyPattern.MatchString(key) &&
		digestPattern.MatchString(digest) && strings.HasSuffix(key, "/"+digest)
}

func (s *Store) acquire(ctx context.Context) error {
	select {
	case s.slots <- struct{}{}:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

// Put takes a staged file whose hash and length have already been checked.
func (s *Store) Put(ctx context.Context, key string, src io.ReadSeeker, size int64, digest string) (err error) {
	if !valid(key, size, digest) || src == nil {
		return errInvalid
	}
	checksum, err := hex.DecodeString(digest)
	if err != nil {
		return errInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	if err = s.acquire(ctx); err != nil {
		return err
	}
	defer func() { <-s.slots }()
	if _, err = src.Seek(0, io.SeekStart); err != nil {
		return errTransfer
	}

	m := s.start()
	_, err = s.client.PutObject(ctx, &s3.PutObjectInput{
		Bucket: &s.bucket, Key: &key, Body: src, ContentLength: &size,
		IfNoneMatch: aws.String("*"), ChecksumSHA256: aws.String(base64.StdEncoding.EncodeToString(checksum)),
	}, m.configure)
	elapsed := time.Since(m.start)
	var response interface{ HTTPStatusCode() int }
	if errors.As(err, &response) && response.HTTPStatusCode() == http.StatusPreconditionFailed {
		// Reuse our slot and deadline, even if every concurrent PUT is a duplicate.
		err = s.get(ctx, key, io.Discard, size, digest)
	}
	m.finish(http.MethodPut, elapsed, err)
	if err != nil {
		return errTransfer
	}
	return nil
}

// Get writes into staging. Callers must discard the output on any error.
func (s *Store) Get(ctx context.Context, key string, dst io.Writer, size int64, digest string) error {
	if !valid(key, size, digest) || dst == nil {
		return errInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	if err := s.acquire(ctx); err != nil {
		return err
	}
	defer func() { <-s.slots }()
	return s.get(ctx, key, dst, size, digest)
}

func (s *Store) get(ctx context.Context, key string, dst io.Writer, size int64, digest string) (err error) {
	m := s.start()
	defer func() { m.finish(http.MethodGet, time.Since(m.start), err) }()
	result, err := s.client.GetObject(ctx, &s3.GetObjectInput{Bucket: &s.bucket, Key: &key}, m.configure)
	if err != nil {
		var missing *types.NoSuchKey
		if errors.As(err, &missing) {
			return os.ErrNotExist
		}
		return errTransfer
	}
	defer result.Body.Close()
	if result.ContentLength != nil && *result.ContentLength != size {
		return errInvalid
	}
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(dst, h), io.LimitReader(result.Body, size+1))
	if err != nil {
		return errTransfer
	}
	if n != size || hex.EncodeToString(h.Sum(nil)) != digest {
		return errInvalid
	}
	return nil
}
