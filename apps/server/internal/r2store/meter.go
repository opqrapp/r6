package r2store

import (
	"io"
	"net/http"
	"sync/atomic"
	"time"

	"github.com/aws/aws-sdk-go-v2/service/s3"
)

// Count HTTP payload reads across SDK retries, excluding local seeks and signing.
type meter struct {
	store          *Store
	start          time.Time
	sent, received atomic.Int64
}

func (s *Store) start() *meter {
	return &meter{store: s, start: time.Now()}
}

func (m *meter) finish(method string, elapsed time.Duration, err error) {
	if report := m.store.report; report != nil {
		report(method, m.sent.Load(), m.received.Load(), elapsed, err != nil)
	}
}

func (m *meter) configure(o *s3.Options) {
	o.HTTPClient = &http.Client{
		Transport:     m,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func (m *meter) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.Body != nil && req.Body != http.NoBody {
		req = req.Clone(req.Context())
		req.Body = &countingBody{req.Body, &m.sent}
	}
	res, err := m.store.transport.RoundTrip(req)
	if err != nil {
		return nil, err
	}
	if res.StatusCode != http.StatusOK || req.Method != http.MethodGet {
		// Limit SDK buffering of error documents and PUT responses.
		res.Body = struct {
			io.Reader
			io.Closer
		}{io.LimitReader(res.Body, 64<<10), res.Body}
	}
	res.Body = &countingBody{res.Body, &m.received}
	return res, nil
}

type countingBody struct {
	io.ReadCloser
	count *atomic.Int64
}

func (b *countingBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.count.Add(int64(n))
	return n, err
}
