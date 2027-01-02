package main

import (
	"io"
	"log"
	"net/http"
	"os"
	"strings"
)

func developmentLogger(worktree, localOnly bool, key string, output io.Writer) *log.Logger {
	if !worktree || localOnly || !validToken(key) || os.Getenv("R6_DEV_LOGS") != "1" {
		return nil
	}
	return log.New(output, "R6LOG ", 0)
}

type developmentResponse struct {
	http.ResponseWriter
	status int
}

func (w *developmentResponse) Unwrap() http.ResponseWriter { return w.ResponseWriter }

func (w *developmentResponse) WriteHeader(status int) {
	if w.status == 0 {
		w.status = status
	}
	w.ResponseWriter.WriteHeader(status)
}

func (w *developmentResponse) Write(data []byte) (int, error) {
	if w.status == 0 {
		w.status = http.StatusOK
	}
	return w.ResponseWriter.Write(data)
}

// Only fixed labels from the matched route may leave the server.
func developmentArea(pattern string) string {
	_, route, _ := strings.Cut(pattern, " ")
	switch {
	case strings.HasSuffix(route, "/access"), strings.Contains(route, "/collaborators"):
		return "access"
	case strings.HasPrefix(route, receivedInvitations), strings.HasPrefix(route, sentInvitations),
		strings.HasPrefix(route, receivedWorkspaceInvitations), strings.HasPrefix(route, sentWorkspaceInvitations):
		return "invite"
	case strings.HasPrefix(route, "/v1/organizations"):
		return "organization"
	case strings.HasPrefix(route, "/v1/auth/"), route == "/v1/me", route == "/v1/session":
		return "auth"
	case strings.Contains(route, "/documents/"), strings.HasSuffix(route, "/comments"):
		return "document"
	case strings.HasSuffix(route, "/changes"), strings.Contains(route, "/presence"), strings.Contains(route, "/assets/"):
		return "sync"
	case strings.HasPrefix(route, "/v1/workspaces"), route == "/v1/management", route == "/v1/archive":
		return "workspace"
	default:
		return "server"
	}
}

func developmentReason(status int) string {
	switch status {
	case http.StatusNotFound:
		return "not-found"
	case http.StatusUnauthorized:
		return "unauthorized"
	case http.StatusForbidden:
		return "forbidden"
	case http.StatusConflict:
		return "conflict"
	case http.StatusTooManyRequests, http.StatusInsufficientStorage:
		return "limited"
	case http.StatusBadRequest, http.StatusMethodNotAllowed, http.StatusRequestEntityTooLarge:
		return "invalid"
	}
	if status >= http.StatusBadRequest {
		return "failure"
	}
	return "ok"
}

func (w *developmentResponse) report(logger *log.Logger, r *http.Request) {
	if w.status == 0 {
		return
	}
	area := developmentArea(r.Pattern)
	method := r.Method
	switch method {
	case http.MethodGet, http.MethodHead:
		if w.status < http.StatusBadRequest && area != "access" &&
			r.Pattern != "GET "+sentInvitations && r.Pattern != "GET "+sentWorkspaceInvitations {
			return
		}
	case http.MethodPost, http.MethodPut, http.MethodPatch, http.MethodDelete:
		if w.status < http.StatusBadRequest && (r.Pattern == presencePattern || r.Pattern == leavePresencePattern) {
			return
		}
	default:
		method = "EVENT"
	}
	logger.Printf("%s %s %d %s", area, method, w.status, developmentReason(w.status))
}
