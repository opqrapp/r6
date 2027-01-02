package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"syscall"
	"time"
)

// The lock covers the first port selection as well as the entire server lifetime.
func (s *server) serveWorktree(server *http.Server, input io.Reader, output io.Writer) error {
	root := filepath.Dir(s.root)
	dir, err := os.OpenFile(root, os.O_RDONLY|syscall.O_DIRECTORY|syscall.O_NOFOLLOW, 0)
	if err != nil {
		return err
	}
	defer dir.Close()
	if err := syscall.Flock(int(dir.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		return fmt.Errorf("lock worktree server directory: %w", err)
	}
	listener, err := listenWorktree(dir)
	if err != nil {
		return err
	}
	defer listener.Close()
	s.configureDevelopmentMail(listener.Addr().String(), developmentScheme, developmentFnox)
	if err := s.open(); err != nil {
		return err
	}
	defer s.catalog.Close()
	defer s.startAgents()()
	defer s.startFeedback(filepath.Join(root, "feedback"))()
	if _, err := fmt.Fprintf(output, "http://%s\n", listener.Addr()); err != nil {
		return err
	}
	if s.developmentLog != nil {
		s.developmentLog.Print("server EVENT 0 started")
		defer s.developmentLog.Print("server EVENT 0 stopped")
	}
	// Close interrupts incomplete request bodies before their handlers return.
	// Keep both the database and the directory lock until that work is done.
	waitForConnections := trackConnections(server)
	defer waitForConnections()
	go func() {
		_, _ = io.Copy(io.Discard, input)
		_ = listener.Close()
	}()
	serveErr := server.Serve(listener)
	if errors.Is(serveErr, net.ErrClosed) || errors.Is(serveErr, http.ErrServerClosed) {
		serveErr = nil
	}

	// WorktreeSyncServer gives the helper one second after closing stdin.
	// Leave time for net/http to drain an interrupted request body.
	close(s.stopping)
	ctx, cancel := context.WithTimeout(context.Background(), 250*time.Millisecond)
	defer cancel()
	if err := server.Shutdown(ctx); err != nil {
		return errors.Join(serveErr, server.Close())
	}
	return serveErr
}

// Every synced workspace stores the full server URL. Never substitute a new port on restart.
func listenWorktree(dir *os.File) (net.Listener, error) {
	path := filepath.Join(dir.Name(), "port")
	port, err := worktreePort(path)
	if errors.Is(err, os.ErrNotExist) {
		if _, err := dir.Readdirnames(1); err != io.EOF {
			return nil, errors.New("missing port in existing worktree server directory")
		}
	} else if err != nil {
		return nil, err
	}
	listener, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port})
	if err != nil {
		return nil, err
	}
	if port == 0 {
		file, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err == nil {
			_, err = fmt.Fprint(file, listener.Addr().(*net.TCPAddr).Port)
			err = errors.Join(err, file.Sync(), file.Close())
		}
		if err != nil {
			listener.Close()
			return nil, err
		}
	}
	return listener, nil
}

func worktreePort(path string) (int, error) {
	file, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return 0, err
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, 6))
	if err != nil {
		return 0, err
	}
	port, err := strconv.ParseUint(string(data), 10, 16)
	if err != nil || port == 0 || port == 8787 || strconv.FormatUint(port, 10) != string(data) {
		return 0, errors.New("invalid worktree server port")
	}
	return int(port), nil
}
