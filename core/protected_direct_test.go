package core

import (
	"errors"
	"io"
	"net"
	"sync/atomic"
	"testing"
	"time"

	C "github.com/metacubex/mihomo/constant"
)

func prepareDirectLeaseTest(t *testing.T) {
	t.Helper()
	preserveProtectionState(t)
	connectionProtected.Store(false)
	invalidateDirectConnections()
	t.Cleanup(invalidateDirectConnections)
}

func TestProtectedInflightDirectTcpCannotRegisterAfterRevocation(t *testing.T) {
	prepareDirectLeaseTest(t)
	guard, err := newDirectGuard(&C.Metadata{Type: C.TUN})
	if err != nil {
		t.Fatal(err)
	}
	invalidateDirectConnections()
	conn, peer := net.Pipe()
	defer peer.Close()
	if _, err := guard.WrapConn(conn); !errors.Is(err, errDirectProtected) {
		t.Fatalf("old TCP dial completed after revocation: %v", err)
	}
	if _, err := conn.Write([]byte("blocked")); !errors.Is(err, io.ErrClosedPipe) {
		t.Fatalf("rejected TCP socket was not closed: %v", err)
	}
}

func TestProtectedInflightDirectUdpCannotRegisterAfterRevocation(t *testing.T) {
	prepareDirectLeaseTest(t)
	guard, err := newDirectGuard(&C.Metadata{Type: C.TUN})
	if err != nil {
		t.Fatal(err)
	}
	invalidateDirectConnections()
	packet := &testDirectPacket{}
	if _, err := guard.WrapPacketConn(packet); !errors.Is(err, errDirectProtected) {
		t.Fatalf("old UDP dial completed after revocation: %v", err)
	}
	if !packet.closed.Load() {
		t.Fatal("rejected UDP socket was not closed")
	}
}

func TestProtectedRegisteredDirectTcpAndUdpCloseBeforeRevocationReturns(t *testing.T) {
	prepareDirectLeaseTest(t)
	guard, err := newDirectGuard(&C.Metadata{Type: C.TUN})
	if err != nil {
		t.Fatal(err)
	}
	conn, peer := net.Pipe()
	defer peer.Close()
	wrapped, err := guard.WrapConn(conn)
	if err != nil {
		t.Fatal(err)
	}
	defer wrapped.Close()
	packet := &testDirectPacket{}
	wrappedPacket, err := guard.WrapPacketConn(packet)
	if err != nil {
		t.Fatal(err)
	}
	defer wrappedPacket.Close()
	invalidateDirectConnections()
	if _, err := wrapped.Write([]byte("blocked")); !errors.Is(err, io.ErrClosedPipe) {
		t.Fatalf("registered TCP remained writable: %v", err)
	}
	if _, err := wrappedPacket.WriteTo([]byte("blocked"), &net.UDPAddr{}); !errors.Is(err, net.ErrClosed) {
		t.Fatalf("registered UDP remained writable: %v", err)
	}
}

func TestProtectedDirectCloseRemovesSocketRegistration(t *testing.T) {
	prepareDirectLeaseTest(t)
	guard, err := newDirectGuard(&C.Metadata{Type: C.TUN})
	if err != nil {
		t.Fatal(err)
	}
	wrapped, err := guard.WrapPacketConn(&testDirectPacket{})
	if err != nil {
		t.Fatal(err)
	}
	if err := wrapped.Close(); err != nil {
		t.Fatal(err)
	}
	directSocketsMu.Lock()
	remaining := len(directSockets)
	directSocketsMu.Unlock()
	if remaining != 0 {
		t.Fatalf("closed socket retained: %d", remaining)
	}
}

func TestProtectedBootstrapDoesNotEnterDirectSocketRegistry(t *testing.T) {
	prepareDirectLeaseTest(t)
	connectionProtected.Store(true)
	guard, err := newDirectGuard(&C.Metadata{Type: C.INNER})
	if err != nil || guard != nil {
		t.Fatalf("bootstrap requires a direct user choice: %v %v", guard, err)
	}
}

type testDirectPacket struct{ closed atomic.Bool }

func (p *testDirectPacket) ReadFrom([]byte) (int, net.Addr, error) {
	return 0, nil, net.ErrClosed
}

func (p *testDirectPacket) WriteTo(data []byte, _ net.Addr) (int, error) {
	if p.closed.Load() {
		return 0, net.ErrClosed
	}
	return len(data), nil
}

func (p *testDirectPacket) Close() error {
	p.closed.Store(true)
	return nil
}

func (p *testDirectPacket) LocalAddr() net.Addr              { return &net.UDPAddr{} }
func (p *testDirectPacket) SetDeadline(time.Time) error      { return nil }
func (p *testDirectPacket) SetReadDeadline(time.Time) error  { return nil }
func (p *testDirectPacket) SetWriteDeadline(time.Time) error { return nil }
