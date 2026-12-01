package core

import (
	"bytes"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"testing"
	"time"
)

type fragmentRecorder struct {
	net.Conn
	writes [][]byte
	limit  int
	err    error
}

func (c *fragmentRecorder) Write(data []byte) (int, error) {
	n := len(data)
	if c.limit > 0 && n > c.limit {
		n = c.limit
	}
	c.writes = append(c.writes, bytes.Clone(data[:n]))
	return n, c.err
}

func (c *fragmentRecorder) Read([]byte) (int, error)         { return 0, io.EOF }
func (c *fragmentRecorder) SetDeadline(time.Time) error      { return nil }
func (c *fragmentRecorder) SetReadDeadline(time.Time) error  { return nil }
func (c *fragmentRecorder) SetWriteDeadline(time.Time) error { return nil }

func testClientHello(t *testing.T, name string) []byte {
	t.Helper()
	recorder := &fragmentRecorder{}
	client := tls.Client(recorder, &tls.Config{ServerName: name})
	if err := client.Handshake(); err == nil {
		t.Fatal("handshake with a recorder unexpectedly succeeded")
	}
	if len(recorder.writes) == 0 {
		t.Fatal("no ClientHello captured")
	}
	return recorder.writes[0]
}

func TestTLSFragmentSplitsSNIAndPreservesStream(t *testing.T) {
	const hostname = "blocked.example.com"
	hello := testClientHello(t, hostname)
	start, length := clientHelloSNI(hello)
	if length != len(hostname) || string(hello[start:start+length]) != hostname {
		t.Fatalf("SNI = %d/%d, expected %s", start, length, hostname)
	}
	recorder := &fragmentRecorder{}
	conn := &tlsFragmentConn{Conn: recorder}
	if conn.WriterReplaceable() || conn.Upstream() != recorder || !conn.ReaderReplaceable() {
		t.Fatal("wrapper must expose its socket but keep the first write")
	}
	if n, err := conn.Write(hello); err != nil || n != len(hello) {
		t.Fatalf("Write = %d, %v", n, err)
	}
	if len(recorder.writes) != 3 || !bytes.Equal(bytes.Join(recorder.writes, nil), hello) {
		t.Fatal("fragmentation changed the stream or did not make three writes")
	}
	if !conn.WriterReplaceable() {
		t.Fatal("completed first write should allow the normal copy fast path")
	}
	for _, fragment := range recorder.writes {
		if bytes.Contains(fragment, []byte(hostname)) {
			t.Fatal("one fragment contains the whole SNI")
		}
	}
	_, _ = conn.Write(hello)
	if len(recorder.writes) != 4 || !bytes.Equal(recorder.writes[3], hello) {
		t.Fatal("a later write was fragmented")
	}
}

func TestTLSFragmentFallbackAndNonTLS(t *testing.T) {
	for _, payload := range [][]byte{
		{22, 3, 3, 0, 100, 1, 0, 0, 90},
		testClientHello(t, "192.0.2.1"),
	} {
		recorder := &fragmentRecorder{}
		conn := &tlsFragmentConn{Conn: recorder}
		n, err := conn.Write(payload)
		if err != nil || n != len(payload) || len(recorder.writes) != 3 {
			t.Fatalf("fallback Write = %d, %v, %d fragments", n, err, len(recorder.writes))
		}
		if !bytes.Equal(bytes.Join(recorder.writes, nil), payload) {
			t.Fatal("fallback changed the stream")
		}
	}
	recorder := &fragmentRecorder{}
	conn := &tlsFragmentConn{Conn: recorder}
	_, _ = conn.Write([]byte("GET / HTTP/1.1\r\n"))
	if len(recorder.writes) != 1 {
		t.Fatal("non-TLS traffic was fragmented")
	}
}

func TestTLSFragmentPropagatesShortWritesAndErrors(t *testing.T) {
	hello := testClientHello(t, "example.com")
	for _, writeErr := range []error{nil, net.ErrClosed} {
		recorder := &fragmentRecorder{limit: 2, err: writeErr}
		conn := &tlsFragmentConn{Conn: recorder}
		n, err := conn.Write(hello)
		wantErr := writeErr
		if wantErr == nil {
			wantErr = io.ErrShortWrite
		}
		if n != 2 || !errors.Is(err, wantErr) || len(recorder.writes) != 1 {
			t.Fatalf("Write = %d, %v, %d writes; want 2, %v, 1", n, err, len(recorder.writes), wantErr)
		}
	}
}

func TestTLSFragmentIsOptInAndTCPOnly(t *testing.T) {
	t.Cleanup(func() { tlsFragmentEnabled.Store(false) })
	recorder := &fragmentRecorder{}
	tlsFragmentEnabled.Store(false)
	if fragmentTLSConnection(recorder, "tcp") != recorder {
		t.Fatal("disabled fragmentation wrapped a connection")
	}
	tlsFragmentEnabled.Store(true)
	if fragmentTLSConnection(recorder, "udp") != recorder {
		t.Fatal("fragmentation wrapped UDP")
	}
	if _, ok := fragmentTLSConnection(recorder, "tcp6").(*tlsFragmentConn); !ok {
		t.Fatal("enabled fragmentation did not wrap TCP")
	}
}

func TestClientHelloSNIRejectsTruncation(t *testing.T) {
	hello := testClientHello(t, "example.com")
	for size := 0; size < len(hello); size++ {
		if _, length := clientHelloSNI(hello[:size]); length != 0 {
			t.Fatalf("accepted truncated ClientHello at %d", size)
		}
	}
}

func FuzzClientHelloSNI(f *testing.F) {
	f.Add([]byte{})
	f.Add([]byte{22, 3, 3, 0, 40, 1})
	f.Fuzz(func(t *testing.T, data []byte) {
		start, length := clientHelloSNI(data)
		if start < 0 || length < 0 || start+length > len(data) {
			t.Fatalf("SNI outside buffer: %d/%d of %d", start, length, len(data))
		}
	})
}
