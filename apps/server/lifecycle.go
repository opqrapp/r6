package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/signal"
	"runtime"
	"strconv"
	"syscall"
	"time"
)

func listen(addr string, activated bool) (net.Listener, error) {
	if !activated {
		return net.Listen("tcp", addr)
	}
	if os.Getenv("LISTEN_PID") != strconv.Itoa(os.Getpid()) || os.Getenv("LISTEN_FDS") != "1" {
		return nil, errors.New("systemd must pass exactly one socket to this process")
	}
	socket := os.NewFile(3, "r6-sync.socket")
	if socket == nil {
		return nil, errors.New("missing r6-sync.socket")
	}
	defer socket.Close()
	return socketListener(socket, addr)
}

func socketListener(socket *os.File, addr string) (net.Listener, error) {
	// Only the Linux deployment host supports SO_ACCEPTCONN on this socket.
	if runtime.GOOS == "linux" {
		accepting, err := syscall.GetsockoptInt(int(socket.Fd()), syscall.SOL_SOCKET, syscall.SO_ACCEPTCONN)
		if err != nil || accepting == 0 {
			return nil, errors.New("r6-sync.socket is not listening")
		}
	}
	listener, err := net.FileListener(socket)
	if err != nil {
		return nil, err
	}
	tcp, ok := listener.Addr().(*net.TCPAddr)
	if !ok || !tcp.IP.IsLoopback() || tcp.String() != addr {
		listener.Close()
		return nil, fmt.Errorf("expected a loopback TCP listener at %s", addr)
	}
	return listener, nil
}

func (s *server) run(httpServer *http.Server, addr string, activated bool) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	listener, err := listen(addr, activated)
	if err != nil {
		return err
	}
	fmt.Printf("http://%s\n", listener.Addr())
	if activated {
		// Only new backend connections can wait on the shared socket during a restart.
		httpServer.SetKeepAlivesEnabled(false)
	}
	httpServer.RegisterOnShutdown(func() { close(s.stopping) })
	done := make(chan error, 1)
	go func() { done <- httpServer.Serve(listener) }()
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
		stop()
	}

	// Keep accepting requests briefly if a transfer started after the installer's check.
	deadline, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	until := time.Now().Add(3 * time.Second)
	for s.transfers.Load() != 0 && time.Now().Before(until) {
		time.Sleep(25 * time.Millisecond)
	}
	return httpServer.Shutdown(deadline)
}
