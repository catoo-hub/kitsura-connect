package core

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"net/http"
	"net/http/httptest"
	"testing"

	N "github.com/metacubex/mihomo/common/net"
	"github.com/metacubex/mihomo/component/dialer"
)

func TestTLSFragmentCoreDialerHandshake(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
	defer server.Close()
	applyOptions(CoreOptions{TLSFragment: true})
	t.Cleanup(func() { applyOptions(CoreOptions{}) })
	conn, err := dialer.DialContext(context.Background(), "tcp", server.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if _, ok := conn.(*tlsFragmentConn); !ok {
		t.Fatal("core dialer did not apply the TLS Fragment option")
	}
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())
	client := tls.Client(conn, &tls.Config{RootCAs: roots, ServerName: "example.com"})
	if err := client.Handshake(); err != nil {
		t.Fatalf("fragmented TLS handshake with certificate validation: %v", err)
	}
}

type fragmentEarlyRecorder struct{ fragmentRecorder }

func (*fragmentEarlyRecorder) NeedHandshake() bool { return true }

func TestTLSFragmentPreservesMihomoCopyAndHandshakeInterfaces(t *testing.T) {
	recorder := &fragmentEarlyRecorder{}
	conn := &tlsFragmentConn{Conn: recorder}
	if !N.NeedHandshake(conn) {
		t.Fatal("wrapper hid the underlying early handshake")
	}
	if N.UnwrapReader(conn) != recorder || N.UnwrapWriter(conn) != conn {
		t.Fatal("copy fast path must retain the first write")
	}
	_, _ = conn.Write(testClientHello(t, "example.com"))
	if len(recorder.writes) != 3 || N.UnwrapWriter(conn) != recorder {
		t.Fatal("copy fast path must resume after fragmented ClientHello")
	}
}
