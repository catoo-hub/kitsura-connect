package core

import (
	"encoding/binary"
	"io"
	"net"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

var tlsFragmentEnabled atomic.Bool

func fragmentTLSConnection(conn net.Conn, network string) net.Conn {
	if !tlsFragmentEnabled.Load() || !strings.HasPrefix(network, "tcp") {
		return conn
	}
	return &tlsFragmentConn{Conn: conn}
}

type tlsFragmentConn struct {
	net.Conn
	mu      sync.Mutex
	written bool
}

func (c *tlsFragmentConn) Upstream() any                   { return c.Conn }
func (c *tlsFragmentConn) ReaderReplaceable() bool         { return true }
func (c *tlsFragmentConn) WriterPossiblyReplaceable() bool { return true }
func (c *tlsFragmentConn) WriterReplaceable() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.written
}

func (c *tlsFragmentConn) Write(data []byte) (int, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.written || len(data) == 0 {
		return c.Conn.Write(data)
	}
	defer func() { c.written = true }()
	if len(data) < 6 || data[0] != 22 || data[1] != 3 || data[5] != 1 {
		return c.Conn.Write(data)
	}
	first, second := len(data)/3, len(data)*2/3
	if start, length := clientHelloSNI(data); length >= 3 {
		first, second = start+length/3, start+length*2/3
	}
	written := 0
	for i, end := range []int{first, second, len(data)} {
		if i > 0 {
			// shortcut: separate TCP writes cannot defeat a DPI that reassembles streams.
			time.Sleep(time.Millisecond)
		}
		n, err := c.Conn.Write(data[written:end])
		written += n
		if err != nil {
			return written, err
		}
		if written != end {
			return written, io.ErrShortWrite
		}
	}
	return written, nil
}

func clientHelloSNI(data []byte) (int, int) {
	if len(data) < 44 || data[0] != 22 || data[1] != 3 || data[5] != 1 {
		return 0, 0
	}
	recordEnd := 5 + int(binary.BigEndian.Uint16(data[3:5]))
	helloEnd := 9 + int(data[6])<<16 + int(data[7])<<8 + int(data[8])
	if recordEnd > len(data) || helloEnd > recordEnd || helloEnd < 44 {
		return 0, 0
	}
	data = data[:helloEnd]
	pos := 44 + int(data[43])
	if pos+2 > len(data) {
		return 0, 0
	}
	pos += 2 + int(binary.BigEndian.Uint16(data[pos:pos+2]))
	if pos >= len(data) {
		return 0, 0
	}
	pos += 1 + int(data[pos])
	if pos+2 > len(data) {
		return 0, 0
	}
	end := pos + 2 + int(binary.BigEndian.Uint16(data[pos:pos+2]))
	if end > len(data) {
		return 0, 0
	}
	for pos += 2; pos+4 <= end; {
		kind := binary.BigEndian.Uint16(data[pos : pos+2])
		length := int(binary.BigEndian.Uint16(data[pos+2 : pos+4]))
		pos += 4
		next := pos + length
		if next > end {
			return 0, 0
		}
		if kind == 0 && length >= 5 {
			namesEnd := pos + 2 + int(binary.BigEndian.Uint16(data[pos:pos+2]))
			if namesEnd > next {
				return 0, 0
			}
			for name := pos + 2; name+3 <= namesEnd; {
				size := int(binary.BigEndian.Uint16(data[name+1 : name+3]))
				if name+3+size > namesEnd {
					return 0, 0
				}
				if data[name] == 0 {
					return name + 3, size
				}
				name += 3 + size
			}
		}
		pos = next
	}
	return 0, 0
}
