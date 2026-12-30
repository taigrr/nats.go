package nats

import (
	"sync"
	"testing"
	"time"
)

func TestTLAFindingNATSC1RequestLeaksRespMapEntry(t *testing.T) {
	t.Skip("TLA finding NATSC-1: not fixed")
	nc := &Conn{Opts: GetDefaultOptions()}
	nc.initNewResp()
	nc.respMux = &Subscription{}
	nc.status = CLOSED
	if _, err := nc.Request("foo", nil, time.Second); err != ErrConnectionClosed {
		t.Fatalf("expected ErrConnectionClosed, got %v", err)
	}
	if n := len(nc.respMap); n != 0 {
		t.Fatalf("respMap leaked %d entries after failed Request", n)
	}
}

func TestTLAFindingNATSC2CallbackAfterCloseIsLost(t *testing.T) {
	t.Skip("TLA finding NATSC-2: not fixed")
	ach := &asyncCallbacksHandler{}
	ach.cond = sync.NewCond(&ach.mu)
	exited := make(chan struct{})
	go func() {
		ach.asyncCBDispatcher()
		close(exited)
	}()
	closedRan := make(chan struct{})
	ach.push(func() { close(closedRan) })
	ach.close()
	errRan := make(chan struct{})
	ach.push(func() { close(errRan) })
	<-closedRan
	<-exited
	select {
	case <-errRan:
	case <-time.After(200 * time.Millisecond):
		t.Fatal("ErrorHandler pushed after close() sentinel was never dispatched")
	}
}
