package main

import (
	"encoding/json/v2"
	"io"
	"log"
	"net/http"
	"sync"
	"time"
)

// All directions are from the server's perspective. Count bytes actually read
// and written, including failed requests. Never record a URL, filename or user.
type trafficRoute string

const (
	workspaceFile    trafficRoute = "workspace"
	personalFile     trafficRoute = "personal"
	personalSnapshot trafficRoute = "snapshots"
	publishedFile    trafficRoute = "published"
	objectPut        trafficRoute = "r2Put"
	objectGet        trafficRoute = "r2Get"
)

type trafficCount struct {
	Requests       uint64 `json:"requests"`
	Failed         uint64 `json:"failed"`
	Received       uint64 `json:"receivedBytes"`
	Sent           uint64 `json:"sentBytes"`
	DurationMicros uint64 `json:"durationMicros"`
}

type attachmentTraffic struct {
	mu           sync.Mutex
	since        time.Time
	active, peak int
	totals       map[trafficRoute]trafficCount
	interval     map[trafficRoute]trafficCount
}

type trafficReport struct {
	Active int                           `json:"activeClientRequests"`
	Peak   int                           `json:"peakClientRequests"`
	Since  time.Time                     `json:"since"`
	AsOf   time.Time                     `json:"asOf"`
	R2     bool                          `json:"r2Enabled"`
	Routes map[trafficRoute]trafficCount `json:"routes"`
}

func (m *attachmentTraffic) record(route trafficRoute, sent, received int64, elapsed time.Duration, failed bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.totals == nil {
		m.totals = make(map[trafficRoute]trafficCount)
	}
	if m.interval == nil {
		m.interval = make(map[trafficRoute]trafficCount)
	}
	for _, counts := range []map[trafficRoute]trafficCount{m.totals, m.interval} {
		c := counts[route]
		c.Requests++
		if failed {
			c.Failed++
		}
		c.Sent += uint64(sent)
		c.Received += uint64(received)
		c.DurationMicros += uint64(elapsed.Microseconds())
		counts[route] = c
	}
}

func (m *attachmentTraffic) remote(method string, sent, received int64, elapsed time.Duration, failed bool) {
	route := objectPut
	if method == http.MethodGet {
		route = objectGet
	}
	m.record(route, sent, received, elapsed, failed)
}

func (s *server) trafficReport() trafficReport {
	m := &s.traffic
	m.mu.Lock()
	defer m.mu.Unlock()
	report := trafficReport{Active: m.active, Peak: m.peak, Since: m.since, AsOf: time.Now().UTC(), R2: s.objects != nil, Routes: map[trafficRoute]trafficCount{}}
	for _, route := range []trafficRoute{workspaceFile, personalFile, personalSnapshot, publishedFile, objectPut, objectGet} {
		report.Routes[route] = m.totals[route]
	}
	return report
}

// Journal non-overlapping deltas so operators can sum busy periods across restarts.
func (s *server) journalTraffic() func() {
	stop, done := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(done)
		ticker := time.NewTicker(time.Minute)
		defer ticker.Stop()
		since := s.traffic.since
		flush := func() {
			m := &s.traffic
			m.mu.Lock()
			report := trafficReport{Active: m.active, Peak: m.peak, Since: since, AsOf: time.Now().UTC(), R2: s.objects != nil, Routes: m.interval}
			m.interval = nil
			m.mu.Unlock()
			since = report.AsOf
			if len(report.Routes) > 0 {
				if raw, err := json.Marshal(report); err == nil {
					log.Printf("attachment-traffic %s", raw)
				}
			}
		}
		for {
			select {
			case <-ticker.C:
				flush()
			case <-stop:
				flush()
				return
			}
		}
	}()
	return func() { close(stop); <-done }
}

type countedBody struct {
	io.ReadCloser
	bytes int64
}

func (b *countedBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.bytes += int64(n)
	return n, err
}

type countedResponse struct {
	http.ResponseWriter
	bytes  int64
	failed bool
	head   bool
}

func (w *countedResponse) Unwrap() http.ResponseWriter { return w.ResponseWriter }
func (w *countedResponse) WriteHeader(status int) {
	if status >= 400 {
		w.failed = true
	}
	w.ResponseWriter.WriteHeader(status)
}
func (w *countedResponse) Write(p []byte) (int, error) {
	n, err := w.ResponseWriter.Write(p)
	if !w.head {
		w.bytes += int64(n)
	}
	if err != nil || n != len(p) {
		w.failed = true
	}
	return n, err
}

func (s *server) measureTraffic(route trafficRoute, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		s.traffic.mu.Lock()
		s.traffic.active++
		s.traffic.peak = max(s.traffic.peak, s.traffic.active)
		s.traffic.mu.Unlock()
		input := &countedBody{ReadCloser: r.Body}
		output := &countedResponse{ResponseWriter: w, head: r.Method == http.MethodHead}
		r.Body = input
		defer func() {
			s.traffic.mu.Lock()
			s.traffic.active--
			s.traffic.mu.Unlock()
			s.traffic.record(route, output.bytes, input.bytes, time.Since(start), output.failed || r.Context().Err() != nil)
		}()
		next(output, r)
	}
}
