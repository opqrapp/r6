package main

import (
	"fmt"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestPrivateUploadsLeaveChangeSlotsFree(t *testing.T) {
	h := serve(t, t.TempDir())
	expect(t, call(h, "POST", changes, seed), 200)
	const uploads = 8
	started := make(chan struct{}, uploads)
	resume := make(chan struct{})
	h.objects = revokingPrivateStore{newMemoryObjects(), func() {
		started <- struct{}{}
		<-resume
	}}
	path := tabsPath + "/" + uid(12) + "/assets"
	done := make(chan *httptest.ResponseRecorder, uploads)
	var group sync.WaitGroup
	defer func() {
		close(resume)
		group.Wait()
		close(done)
		for w := range done {
			expect(t, w, 204)
		}
	}()
	for i := range uploads {
		group.Go(func() {
			body := strings.Repeat(fmt.Sprint(i), 4<<20)
			done <- call(h, "PUT", path+"/"+checksum(body), body)
		})
	}
	deadline := time.After(5 * time.Second)
	for i := range uploads {
		select {
		case <-started:
		case w := <-done:
			t.Fatalf("only %d uploads started before %d %s", i, w.Code, w.Body.String())
		case <-deadline:
			t.Fatalf("only %d uploads started", i)
		}
	}
	events(t, h, 0)
	probe := fmt.Sprintf(`[{"hash":%q,"size":1}]`, checksum("x"))
	expect(t, call(h, "POST", path, probe), 503)
}

func TestPrivateReadsBypassBusyChangeSlots(t *testing.T) {
	h := serve(t, t.TempDir())
	h.objects = newMemoryObjects()
	expect(t, call(h, "POST", changes, seed), 200)
	for range cap(h.slots) {
		h.slots <- struct{}{}
	}
	path := tabsPath + "/" + uid(12) + "/assets"
	probe := fmt.Sprintf(`[{"hash":%q,"size":1}]`, checksum("x"))
	expect(t, call(h, "HEAD", tabsPath, ""), 200)
	expect(t, call(h, "HEAD", path+"/"+checksum("x"), ""), 404)
	expect(t, call(h, "GET", path+"/"+checksum("x"), ""), 404)
	expect(t, call(h, "POST", path, probe), 200)
}
