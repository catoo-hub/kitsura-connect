package core

import (
	"io"
	"net"
	"sync"
	"sync/atomic"

	"github.com/metacubex/mihomo/adapter/outbound"
	C "github.com/metacubex/mihomo/constant"
)

var directEpoch atomic.Uint64
var directSocketsMu sync.Mutex
var directSockets = map[*directSocket]struct{}{}

type directGuard struct{ epoch uint64 }

func newDirectGuard(metadata *C.Metadata) (outbound.DirectGuard, error) {
	if metadata.Type == C.INNER {
		return nil, nil
	}
	epoch := directEpoch.Load()
	if err := guardDirectDial(metadata); err != nil {
		return nil, err
	}
	return directGuard{epoch: epoch}, nil
}

func (g directGuard) register(closer io.Closer) (*directSocket, error) {
	directSocketsMu.Lock()
	if g.epoch != directEpoch.Load() {
		directSocketsMu.Unlock()
		_ = closer.Close()
		return nil, errDirectProtected
	}
	socket := &directSocket{closer: closer}
	directSockets[socket] = struct{}{}
	directSocketsMu.Unlock()
	return socket, nil
}

func (g directGuard) WrapConn(conn net.Conn) (net.Conn, error) {
	socket, err := g.register(conn)
	if err != nil {
		return nil, err
	}
	return &guardedDirectConn{Conn: conn, socket: socket}, nil
}

func (g directGuard) WrapPacketConn(conn net.PacketConn) (net.PacketConn, error) {
	socket, err := g.register(conn)
	if err != nil {
		return nil, err
	}
	return &guardedDirectPacketConn{PacketConn: conn, socket: socket}, nil
}

func invalidateDirectConnections() {
	directSocketsMu.Lock()
	directEpoch.Add(1)
	sockets := directSockets
	directSockets = map[*directSocket]struct{}{}
	directSocketsMu.Unlock()
	for socket := range sockets {
		_ = socket.closer.Close()
	}
}

type directSocket struct{ closer io.Closer }

func (s *directSocket) close() error {
	directSocketsMu.Lock()
	delete(directSockets, s)
	directSocketsMu.Unlock()
	return s.closer.Close()
}

type guardedDirectConn struct {
	net.Conn
	socket *directSocket
}

func (c *guardedDirectConn) Close() error { return c.socket.close() }

type guardedDirectPacketConn struct {
	net.PacketConn
	socket *directSocket
}

func (c *guardedDirectPacketConn) Close() error { return c.socket.close() }
