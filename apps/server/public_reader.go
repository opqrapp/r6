package main

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"r6/server/internal/auth"
)

// Only these routes can be served without a workspace or development session.
func (s *server) registerPublicReader() {
	s.readerSlots = make(chan struct{}, 4)
	s.publicReader.HandleFunc("GET /p/{token}", s.readPublication)
	s.publicReader.Handle("POST /p/{token}", http.NewCrossOriginProtection().Handler(http.HandlerFunc(s.readPublication)))
	s.publicReader.HandleFunc("GET /p/{token}/assets/{source}/{row}/{part}", s.measureTraffic(publishedFile, s.readPublication))
}

func (s *server) readPublication(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("X-Robots-Tag", "noindex, nofollow, noarchive")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'")
	if !s.limits.accept("public-read", 3600) {
		limited(w)
		return
	}
	token := r.PathValue("token")
	if !hash.MatchString(token) {
		readerFault(w, r, sql.ErrNoRows)
		return
	}
	meta, err := s.publicPage(r.Context(), token, false)
	if err != nil {
		readerFault(w, r, err)
		return
	}
	if r.Method == http.MethodPost {
		s.unlockPublication(w, r, token, meta.Password)
		return
	}
	if !readerAuthorized(r, token, meta.Password) {
		readerLocked(w, r)
		return
	}
	// Slow public downloads must never occupy the slots used to stop a publication.
	select {
	case s.readerSlots <- struct{}{}:
		defer func() { <-s.readerSlots }()
	case <-r.Context().Done():
		return
	case <-time.After(5 * time.Second):
		readerFault(w, r, context.DeadlineExceeded)
		return
	}
	page, err := s.publicPage(r.Context(), token, true)
	if err != nil {
		readerFault(w, r, err)
		return
	}
	if page.ExpiresAt != 0 && page.ExpiresAt <= time.Now().Unix() {
		readerFault(w, r, sql.ErrNoRows)
		return
	}
	// An administrator may have changed the password after the metadata read.
	if !readerAuthorized(r, token, page.Password) {
		readerLocked(w, r)
		return
	}
	if r.PathValue("source") != "" {
		s.publicAttachment(w, r, page)
		return
	}
	renderReader(w, r, http.StatusOK, publicationView(token, page))
}

func readerFault(w http.ResponseWriter, r *http.Request, err error) {
	if errors.Is(err, sql.ErrNoRows) {
		renderReader(w, r, http.StatusNotFound, readerView{Message: "이 링크로는 문서를 열 수 없습니다."})
		return
	}
	renderReader(w, r, http.StatusServiceUnavailable, readerView{Message: "잠시 후 다시 시도해 주세요."})
}

func readerLocked(w http.ResponseWriter, r *http.Request) {
	if r.PathValue("source") != "" {
		readerFault(w, r, sql.ErrNoRows)
		return
	}
	renderReader(w, r, http.StatusOK, readerView{Locked: true})
}

const readerCookie = "pado_reader"

// Bind each login to the server process, link and current password verifier.
var readerKey = []byte(auth.Secret())

func readerSignature(token, expiry string, password []byte) string {
	mac := hmac.New(sha256.New, readerKey)
	mac.Write([]byte(token + "." + expiry + "."))
	mac.Write(password)
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func readerAuthorized(r *http.Request, token string, password []byte) bool {
	if len(password) == 0 {
		return true
	}
	cookie, err := r.Cookie(readerCookie)
	if err != nil {
		return false
	}
	expiry, signature, _ := strings.Cut(cookie.Value, ".")
	until, err := strconv.ParseInt(expiry, 10, 64)
	if err != nil || until <= time.Now().Unix() {
		return false
	}
	return hmac.Equal([]byte(signature), []byte(readerSignature(token, expiry, password)))
}

func (s *server) unlockPublication(w http.ResponseWriter, r *http.Request, token string, password []byte) {
	path := "/p/" + token
	if len(password) == 0 {
		http.Redirect(w, r, path, http.StatusSeeOther)
		return
	}
	if !s.limits.accept("public-unlock", 120) || !s.limits.accept("public-unlock:"+token, 10) {
		w.Header().Set("Retry-After", "60")
		renderReader(w, r, http.StatusTooManyRequests, readerView{Locked: true, Message: "1분 뒤에 다시 시도해 주세요."})
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 1024)
	if err := r.ParseForm(); err != nil || len(r.PostForm["password"]) != 1 {
		renderReader(w, r, http.StatusBadRequest, readerView{Locked: true, Message: "암호를 다시 입력해 주세요."})
		return
	}
	value := r.PostForm.Get("password")
	if !verifyPublicPassword(password, value) {
		renderReader(w, r, http.StatusForbidden, readerView{Locked: true, Message: "암호가 일치하지 않습니다."})
		return
	}
	expiry := strconv.FormatInt(time.Now().Add(12*time.Hour).Unix(), 10)
	http.SetCookie(w, &http.Cookie{
		Name: readerCookie, Value: expiry + "." + readerSignature(token, expiry, password),
		Path: path, Secure: s.worktreeKey == "", HttpOnly: true, SameSite: http.SameSiteLaxMode,
	})
	http.Redirect(w, r, path, http.StatusSeeOther)
}
