package main

import (
	"context"
	"crypto/subtle"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"flag"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"r6/server/internal/agents"
	"r6/server/internal/auth"
	"r6/server/internal/catalog"
	"r6/server/internal/comments"
	"r6/server/internal/r2store"
)

const (
	maxPayload = 64 << 20
	maxAsset   = 128 << 20
)

var (
	uuid        = regexp.MustCompile(`^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$`)
	hash        = regexp.MustCompile(`^[0-9a-f]{64}$`)
	errInvalid  = errors.New("invalid")
	errTooLarge = errors.New("too-large")
	errConflict = errors.New("conflict")
	errMissing  = errors.New("missing-asset")
	errReadOnly = catalog.ErrReadOnly
)

type server struct {
	feedback  feedbackService
	root      string
	localOnly bool
	// Serialize trash, membership and sharing changes with the final authorization and commit of writes.
	workspaceWrites       sync.RWMutex
	catalog               *catalog.Store
	adminEmails           map[string]bool
	google                *auth.Google
	agentModels           *agents.Client
	developmentLinks      *developmentLinks
	developmentLog        *log.Logger
	sendInvitationMail    func(context.Context, catalog.Invitation) error
	agentWork             chan string
	agentScan             chan struct{}
	worktreeKey, probeKey string
	limits                admission
	presence              presenceRegistry
	quota                 quota
	objects               objectStore
	traffic               attachmentTraffic
	transferUploads       transferUploadCache
	mux                   *http.ServeMux
	publicReader          http.ServeMux
	readerSlots           chan struct{}
	privateAssetSlots     chan struct{}
	requests              chan struct{}
	slots                 chan struct{}
	stopping              chan struct{}
	transfers             atomic.Int32 // At most one per admitted request, excluding idle polls and HEAD.
	mu                    sync.Mutex
	waiters               map[string]*watch
}

func main() {
	addr := flag.String("addr", "127.0.0.1:8787", "listen address")
	activated := flag.Bool("systemd-socket", false, "use the listening socket passed by systemd at -addr")
	data := flag.String("data", "r6-data", "workspace directory")
	worktree := flag.Bool("worktree", false, "serve a private loopback address until stdin closes")
	devFeedback := flag.Bool("dev-feedback", false, "publish development feedback from a loopback server")
	localOnly := flag.Bool("local-only", false, "disable changes and assets in the local worktree app")
	config := flag.String("google-oauth", "", "path to a Google Desktop OAuth JSON file")
	migrate := flag.Bool("sync-attachments", false, "offline upload of existing attachments to R2")
	flag.Parse()
	if *devFeedback && (*activated || *migrate || (!*worktree && *addr != "127.0.0.1:8787")) {
		log.Fatal("-dev-feedback requires a development server on loopback")
	}
	if *migrate && (*worktree || *activated || *localOnly) {
		log.Fatal("-sync-attachments requires offline access")
	}
	if *worktree && *activated {
		log.Fatal("-worktree and -systemd-socket cannot be combined")
	}
	if *localOnly && !*worktree {
		log.Fatal("-local-only requires -worktree")
	}
	var key string
	if *worktree {
		key = os.Getenv("R6_SYNC_TOKEN")
		if !validToken(key) {
			log.Fatal("invalid worktree identity")
		}
	}
	diagnostics := developmentLogger(*worktree, *localOnly, key, os.Stderr)
	if diagnostics != nil {
		// The embedded helper's stderr is reserved for sanitized records.
		log.SetOutput(io.Discard)
	}
	fatal := func(err error) {
		if diagnostics != nil {
			diagnostics.Print("server EVENT 0 failure")
		}
		log.Fatal(err)
	}
	handler, err := newHandler(*data, *localOnly)
	if err != nil {
		fatal(err)
	}
	if *devFeedback {
		handler.feedback.mode = feedbackDev
	}
	if !*worktree {
		store, err := r2store.Open(handler.traffic.remote)
		if err != nil {
			log.Fatal(err)
		}
		if store != nil {
			handler.objects = store
		}
		if *migrate {
			if err := handler.syncAttachments(context.Background()); err != nil {
				log.Fatal(err)
			}
			writeTrafficSummary(handler.trafficReport())
			return
		}
	}
	handler.worktreeKey = key
	handler.developmentLog = diagnostics
	if *activated {
		handler.configureInvitationMail()
		handler.probeKey = os.Getenv("R6_PROBE_TOKEN")
		if !validToken(handler.probeKey) || *config == "" {
			log.Fatal("set R6_PROBE_TOKEN and -google-oauth")
		}
	}
	handler.google, err = googleConfig(*config)
	if err != nil {
		fatal(err)
	}
	httpServer := &http.Server{
		Handler: handler, ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout: 5 * time.Minute, WriteTimeout: 6 * time.Minute,
		IdleTimeout: time.Minute, MaxHeaderBytes: 16 << 10,
	}
	if *worktree {
		if err := handler.serveWorktree(httpServer, os.Stdin, os.Stdout); err != nil {
			fatal(err)
		}
		return
	}
	// The systemd unit already holds .writer.lock through flock.
	if !*activated {
		lock, err := handler.lockWriter()
		if err != nil {
			log.Fatal(err)
		}
		defer lock.Close()
	}
	if err := handler.open(); err != nil {
		log.Fatal(err)
	}
	defer handler.catalog.Close()
	defer handler.journalTraffic()()
	defer handler.startAgents()()
	if *activated {
		handler.feedback.mode = feedbackHosted
		defer handler.startFeedback("/var/lib/r6-feedback")()
	} else if *devFeedback {
		defer handler.startFeedback(filepath.Join(filepath.Dir(handler.root), "feedback"))()
	}
	if err := handler.run(httpServer, *addr, *activated); err != nil {
		log.Fatal(err)
	}
}

func googleConfig(path string) (*auth.Google, error) {
	if path != "" {
		return auth.Load(path)
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return nil, err
	}
	g, err := auth.Load(filepath.Join(home, ".config", "r6", "google-oauth-dev.json"))
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return g, err
}

func (s *server) open() error {
	models, err := agents.Open(filepath.Dir(s.root), s.worktreeKey != "")
	if err != nil {
		return err
	}
	s.agentModels = models
	db, err := catalog.Open(filepath.Dir(s.root))
	if err != nil {
		return err
	}
	s.catalog = db
	if len(s.adminEmails) > 0 {
		if err := db.BindServerAdmins(context.Background(), s.adminEmails); err != nil {
			db.Close()
			return err
		}
	}
	return nil
}

func newHandler(root string, localOnly bool) (*server, error) {
	root, err := filepath.Abs(root)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(root, 0700); err != nil {
		return nil, err
	}
	s := &server{
		traffic:   attachmentTraffic{since: time.Now().UTC()},
		localOnly: localOnly, root: filepath.Join(root, "v2"), mux: http.NewServeMux(),
		requests: make(chan struct{}, 128), slots: make(chan struct{}, 4),
		privateAssetSlots: make(chan struct{}, r2store.MaxConcurrentTransfers),
		agentWork:         make(chan string, 128), agentScan: make(chan struct{}, 1),
		stopping: make(chan struct{}), waiters: make(map[string]*watch),
	}
	s.mux.HandleFunc("POST /v1/auth/google/start", s.start)
	s.mux.HandleFunc("POST /v1/auth/google/finish", s.finish)
	s.mux.HandleFunc("GET /v1/me", s.me)
	s.mux.HandleFunc("DELETE /v1/session", s.logout)
	s.mux.HandleFunc("POST /v1/organizations", s.changeOrganization)
	s.mux.HandleFunc("PATCH /v1/organizations/{organization}", s.changeOrganization)
	s.mux.HandleFunc("DELETE /v1/organizations/{organization}", s.changeOrganization)
	const directory = "/v1/organizations/{organization}/agents"
	for _, route := range []string{"GET " + directory, "POST " + directory,
		"PUT " + directory + "/{agent}", "DELETE " + directory + "/{agent}", "POST " + directory + "/{agent}/test"} {
		s.mux.HandleFunc(route, s.organizationAgents)
	}
	const members = "/v1/organizations/{organization}/members"
	s.mux.HandleFunc("GET "+members, s.listOrganizationMembers)
	s.mux.HandleFunc("GET /v1/organizations/{organization}/spaces", s.listOrganizationSpaces)
	s.registerInvitations()
	s.mux.HandleFunc("POST "+members+"/{member}/removal", s.reviewOrRemoveMember)
	s.mux.HandleFunc("PUT "+members+"/{member}", s.changeOrganization)
	s.mux.HandleFunc("DELETE "+members+"/{member}", s.changeOrganization)
	s.mux.HandleFunc("POST /v1/archive", s.archive)
	s.mux.HandleFunc("GET /v1/workspaces", s.list)
	s.mux.HandleFunc("POST /v1/workspaces", s.register)
	s.mux.HandleFunc("POST /v1/workspaces/default", s.defaultWorkspace)
	s.mux.HandleFunc("GET /v1/workspaces/{workspace}", s.details)
	s.mux.HandleFunc("PATCH /v1/workspaces/{workspace}", s.updateWorkspace)
	s.mux.HandleFunc("POST /v1/feedback", s.receiveFeedback)
	s.mux.HandleFunc("GET /v1/feedback/{id}", s.receiveFeedback)
	if localOnly {
		return s, nil
	}
	s.adminEmails = serverAdminEmails(os.Getenv("R6_ADMIN_EMAILS"))
	s.mux.HandleFunc("GET /v1/admin", s.adminPage)
	s.registerPublicReader()
	const prefix = "/v1/workspaces/{workspace}/"
	s.mux.HandleFunc("GET "+prefix+"access", s.workspaceAccess)
	s.mux.HandleFunc("POST "+prefix+"access", s.workspaceAccess)
	s.mux.HandleFunc("PUT "+prefix+"access", s.workspaceAccess)
	s.mux.HandleFunc("GET /v1/management", s.managementInbox)
	s.mux.HandleFunc("POST /v1/workspaces/{workspace}/management", s.manageWorkspace)
	s.mux.HandleFunc("GET "+prefix+"transfer-approvals", s.transferApprovals)
	s.mux.HandleFunc("POST "+prefix+"transfer-approvals", s.transferApprovals)
	s.registerPrivateAssets(prefix)
	s.mux.HandleFunc("POST "+prefix+"private-tabs", s.measureTraffic(personalSnapshot, s.privateTabs))
	s.mux.HandleFunc("GET "+prefix+"private-tabs/{tab}", s.measureTraffic(personalSnapshot, s.privateTabs))
	s.mux.HandleFunc("POST "+prefix+"private-tabs/{tab}", s.measureTraffic(personalSnapshot, s.privateTabs))
	s.mux.HandleFunc(presencePattern, s.exchangePresence)
	s.mux.HandleFunc(leavePresencePattern, s.leavePresence)
	s.registerPublications(prefix)
	s.mux.HandleFunc("GET "+prefix+"entries", s.entries)
	s.mux.HandleFunc("POST "+prefix+"transfers", s.transfer)
	s.mux.HandleFunc("GET "+prefix+"search-text", s.searchText)
	s.mux.HandleFunc("GET "+prefix+"members", s.members)
	s.mux.HandleFunc("GET "+prefix+"agent-runs", s.agentRuns)
	s.mux.HandleFunc("POST "+prefix+"agent-runs/{run}/retry", s.retryAgent)
	s.mux.HandleFunc("POST "+prefix+"agent-runs/{run}/apply", s.decideAgent)
	s.mux.HandleFunc("POST "+prefix+"agent-runs/{run}/reject", s.decideAgent)
	s.mux.HandleFunc("GET "+prefix+"comments", s.pullComments)
	s.mux.HandleFunc("POST "+prefix+"comments", s.postComment)
	s.mux.HandleFunc("HEAD "+prefix+"changes", s.head)
	s.mux.HandleFunc("GET "+prefix+"changes", s.pull)
	s.mux.HandleFunc("POST "+prefix+"changes", s.push)
	s.mux.HandleFunc("GET "+prefix+"assets/{hash}", s.measureTraffic(workspaceFile, s.download))
	s.mux.HandleFunc("PUT "+prefix+"assets/{hash}", s.measureTraffic(workspaceFile, s.upload))
	for _, path := range []string{prefix + "collaborators", prefix + "documents/{document}/collaborators"} {
		s.mux.HandleFunc("GET "+path, s.listCollaborators)
		s.mux.HandleFunc("PUT "+path, s.changeCollaborator)
		s.mux.HandleFunc("DELETE "+path+"/{collaborator}", s.changeCollaborator)
	}
	return s, nil
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if s.developmentLinks != nil && s.developmentLinks.open(w, r) {
		return
	}
	reader := !s.localOnly && strings.HasPrefix(r.URL.Path, "/p/")
	if !reader && s.worktreeKey != "" && (len(r.Header.Values("X-R6-Worktree")) != 1 ||
		subtle.ConstantTimeCompare([]byte(r.Header.Get("X-R6-Worktree")), []byte(s.worktreeKey)) != 1) {
		w.Header().Set("WWW-Authenticate", "Bearer")
		fail(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if s.developmentLog != nil && !reader {
		response := &developmentResponse{ResponseWriter: w}
		w = response
		// Session authentication replaces r before ServeMux sets its pattern.
		defer func() { response.report(s.developmentLog, r) }()
	}
	if r.URL.Path == "/internal/status" {
		s.probe(w, r)
		return
	}
	select {
	case s.requests <- struct{}{}:
		defer func() { <-s.requests }()
	default:
		fail(w, http.StatusServiceUnavailable, "busy")
		return
	}
	if strings.HasPrefix(r.URL.Path, feedbackFiles) {
		s.feedbackFile(w, r)
		return
	}
	if reader {
		s.publicReader.ServeHTTP(w, r)
		return
	}
	if !s.localOnly && serveHome(w, r) {
		return
	}
	worktreeLogin := r.Method == http.MethodPost && r.URL.Path == "/v1/auth/worktree" &&
		s.localOnly && validToken(s.worktreeKey)
	if worktreeLogin || r.URL.Path == "/v1/auth/google/start" || r.URL.Path == "/v1/auth/google/finish" {
		if !s.limits.accept("login", 120) {
			limited(w)
			return
		}
		if worktreeLogin {
			// Google.Finish rejects empty subjects. Reserve the empty subject for this local account.
			s.issueSession(w, r, auth.Identity{Subject: "", Email: "worktree@example.invalid"})
			return
		}
	} else {
		user := s.session(w, r)
		if user == "" {
			return
		}
		if !s.limits.accept(user, 1800) {
			limited(w)
			return
		}
		r = r.WithContext(withUser(r.Context(), user))
	}
	s.mux.ServeHTTP(w, r)
}

func validToken(token string) bool {
	return len(token) >= 32 && len(token) <= 128 && strings.IndexFunc(token, func(r rune) bool { return r < 33 || r > 126 }) < 0
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if err := json.MarshalWrite(w, value); err != nil {
		log.Printf("response: %v", err)
	}
}

func fail(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]string{"error": code})
}

// Reads and transient presence updates may be canceled when a window switches documents.
func readFault(w http.ResponseWriter, r *http.Request, err error) {
	transient := r.Pattern == presencePattern || r.Pattern == leavePresencePattern
	readOnly := r.Method == http.MethodGet || r.Method == http.MethodHead
	if (readOnly || transient) && r.Context().Err() == context.Canceled && errors.Is(err, context.Canceled) {
		return
	}
	fault(w, err)
}

func fault(w http.ResponseWriter, err error) {
	var tooLarge *http.MaxBytesError
	switch {
	case errors.Is(err, errObjectUnavailable):
		fail(w, http.StatusServiceUnavailable, "attachment-store-unavailable")
	case errors.Is(err, errReadOnly):
		fail(w, http.StatusForbidden, "read-only")
	case errors.Is(err, sql.ErrNoRows):
		fail(w, 404, "not-found")
	case errors.Is(err, catalog.ErrLimit), errors.Is(err, errStorage):
		fail(w, 507, err.Error())
	case errors.Is(err, catalog.ErrConflict):
		fail(w, 409, err.Error())
	case errors.As(err, &tooLarge), errors.Is(err, errTooLarge), errors.Is(err, comments.ErrTooLarge):
		fail(w, http.StatusRequestEntityTooLarge, "too-large")
	case errors.Is(err, errInvalid), errors.Is(err, comments.ErrInvalid):
		fail(w, http.StatusBadRequest, errInvalid.Error())
	case errors.Is(err, errConflict), errors.Is(err, errMissing), errors.Is(err, comments.ErrConflict):
		fail(w, http.StatusConflict, err.Error())
	default:
		log.Printf("store: %v", err)
		fail(w, http.StatusInternalServerError, "internal")
	}
}
