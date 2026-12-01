package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func preserveProtectionState(t *testing.T) {
	t.Helper()
	protected, direct, ready, running := connectionProtected.Load(), protectedDirectAllowed.Load(), tunReady.Load(), isRunning.Load()
	t.Cleanup(func() {
		connectionProtected.Store(protected)
		protectedDirectAllowed.Store(direct)
		tunReady.Store(ready)
		isRunning.Store(running)
	})
}

func protectedRaw(t *testing.T, params *SetupParams) (*config.RawConfig, *config.Config, string) {
	t.Helper()
	raw, err := unmarshalRawConfig([]byte(`mode: direct
ipv6: false
dns:
  enable: true
  nameserver: [system://]
  nameserver-policy: {"+.example.test": 8.8.8.8}
  fallback: [9.9.9.9]
  direct-nameserver: [8.8.4.4]
proxies:
  - {name: node, type: socks5, server: 127.0.0.1, port: 1, udp: false}
  - {name: direct-alias, type: direct}
profile: {store-selected: true}
proxy-groups:
  - {name: GLOBAL, type: select, proxies: [DIRECT]}
  - {name: Old, type: fallback, proxies: [DIRECT, node]}
rules: ["DOMAIN-SUFFIX,example.test,DIRECT", "GEOIP,CN,DIRECT", "MATCH,DIRECT"]
tun:
  enable: false
  device: UntrustedProfileDevice
  strict-route: false
  dns-mode: disabled
  route-address: [10.0.0.0/8]
  route-exclude-address: [203.0.113.0/24]
  include-interface: [Ethernet]
  exclude-interface: [Wi-Fi]
  include-uid: [1]
  exclude-src-port: [443]
  exclude-dst-port: [443]
`))
	if err != nil {
		t.Fatal(err)
	}
	smart := protectProfile(raw, params)
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	return raw, cfg, smart
}

func TestProtectedProfileOverridesRulesTunAndDns(t *testing.T) {
	raw, cfg, smart := protectedRaw(t, &SetupParams{ProtectConnection: true})
	if raw.Mode != tunnel.Global || !raw.IPv6 || !reflect.DeepEqual(raw.Rule, []string{"MATCH,GLOBAL", "MATCH,REJECT"}) {
		t.Fatalf("unsafe routing: %s %t %v", raw.Mode, raw.IPv6, raw.Rule)
	}
	if cfg.Profile.StoreSelected {
		t.Fatal("an old core cache can override the explicit protected location")
	}
	if !raw.Tun.Enable || raw.Tun.Device != protectedTunDevice || !raw.Tun.AutoRoute || !raw.Tun.AutoDetectInterface || !raw.Tun.StrictRoute || raw.Tun.DNSMode == "disabled" {
		t.Fatalf("unsafe TUN: %+v", raw.Tun)
	}
	if len(raw.Tun.RouteExcludeAddress)+len(raw.Tun.IncludeInterface)+len(raw.Tun.ExcludeInterface)+len(raw.Tun.IncludeUID)+len(raw.Tun.ExcludeSrcPort)+len(raw.Tun.ExcludeDstPort) != 0 {
		t.Fatalf("profile bypass survived: %+v", raw.Tun)
	}
	if len(raw.Tun.RouteAddress) != 2 || raw.Tun.RouteAddress[1] != netip.MustParsePrefix("::/0") {
		t.Fatalf("not every IP family is routed: %v", raw.Tun.RouteAddress)
	}
	if raw.DNS.NameServerPolicy != nil || len(raw.DNS.DirectNameServer)+len(raw.DNS.Fallback) != 0 {
		t.Fatalf("uncontrolled DNS survived: %+v", raw.DNS)
	}
	for _, server := range cfg.DNS.NameServer {
		if server.ProxyName != globalProxyName {
			t.Fatalf("DNS is not pinned to GLOBAL: %+v", server)
		}
	}
	global := cfg.Proxies[globalProxyName].Adapter().(pickableGroup)
	if global.Now() != smart {
		t.Fatalf("default location = %q", global.Now())
	}
	selected := cfg.Proxies[smart].Adapter().(pickableGroup)
	if selected.Now() != "node" {
		t.Fatalf("Smart selected an unsafe proxy: %q", selected.Now())
	}
	if cfg.Proxies[globalProxyName].SupportUDP() {
		t.Fatal("the TCP-only node unexpectedly supports UDP")
	}
}

func TestProtectedDirectRequiresSeparateExplicitIntent(t *testing.T) {
	for _, allowed := range []bool{false, true} {
		_, cfg, smart := protectedRaw(t, &SetupParams{
			ProtectConnection: true, AllowDirect: allowed,
			SelectedMap: map[string]string{globalProxyName: "DIRECT"},
		})
		want := smart
		if allowed {
			want = "DIRECT"
		}
		if got := cfg.Proxies[globalProxyName].Adapter().(pickableGroup).Now(); got != want {
			t.Fatalf("allow-direct=%t selected %q, want %q", allowed, got, want)
		}
	}
}

func TestProtectedEmptyProviderRejects(t *testing.T) {
	raw := config.DefaultRawConfig()
	raw.ProxyProvider = map[string]map[string]any{"empty": {"type": "file", "path": "test-empty-provider.yaml"}}
	smart := protectProfile(raw, &SetupParams{ProtectConnection: true})
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	if got := cfg.Proxies[smart].Adapter().(pickableGroup).Now(); got != "REJECT" {
		t.Fatalf("empty provider = %q, want REJECT", got)
	}
}

func TestProtectedProviderDirectAliasCannotBecomeAutomatic(t *testing.T) {
	raw := config.DefaultRawConfig()
	raw.ProxyProvider = map[string]map[string]any{"aliases": {
		"type": "inline", "payload": []map[string]any{{"name": "alias", "type": "direct"}},
	}}
	smart := protectProfile(raw, &SetupParams{ProtectConnection: true})
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	if got := cfg.Proxies[smart].Adapter().(pickableGroup).Now(); got != "REJECT" {
		t.Fatalf("provider Direct alias selected automatically: %q", got)
	}
}

func TestProtectedConfigDoesNotRewriteSubscription(t *testing.T) {
	path := filepath.Join(t.TempDir(), "subscription.yaml")
	original := []byte("rules: [MATCH,DIRECT]\n")
	if err := os.WriteFile(path, original, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := loadProtectedConfig(&SetupParams{ProtectConnection: true}, path); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(path)
	if err != nil || string(got) != string(original) {
		t.Fatalf("subscription modified: %q %v", got, err)
	}
}

func TestProtectedBaseIsAppliedAfterTheFullOverlay(t *testing.T) {
	path := writeBaseProfile(t, baseProfile)
	params := &SetupParams{
		ProtectConnection: true,
		Base:              &SetupBase{Path: path, Overlay: `{"mode":"direct","ipv6":false,"tun":{"enable":false},"rules":["MATCH,DIRECT"]}`},
	}
	cfg, err := loadProtectedConfig(params, filepath.Join(t.TempDir(), "config.yaml"))
	if err != nil {
		t.Fatal(err)
	}
	if cfg.General.Mode != tunnel.Global || !cfg.General.Tun.Enable || !cfg.General.Tun.StrictRoute || len(cfg.Rules) != 2 {
		t.Fatalf("base or overlay escaped protection: %+v", cfg.General)
	}
	if cfg.Proxies[globalProxyName].Adapter().(pickableGroup).Now() == "DIRECT" {
		t.Fatal("raw MATCH,DIRECT became the protected location")
	}
}

func TestProtectedInvalidProfileDoesNotFallBackToDirect(t *testing.T) {
	preserveProtectionState(t)
	recordRoutes(t)
	previous := C.Path.HomeDir()
	C.SetHomeDir(t.TempDir())
	t.Cleanup(func() { C.SetHomeDir(previous) })
	if err := os.WriteFile(runningConfigPath(), []byte("proxies: [invalid"), 0o600); err != nil {
		t.Fatal(err)
	}
	withCurrentConfig(t, nil)
	connectionProtected.Store(true)
	isRunning.Store(true)
	if err := applyConfig(&SetupParams{ProtectConnection: true}); err == nil {
		t.Fatal("bad protected config accepted")
	}
	if currentConfig != nil || isRunning.Load() || !connectionProtected.Load() {
		t.Fatal("invalid profile relaxed protection")
	}
}

func TestProtectedRpcDirectSelectionAndRevocation(t *testing.T) {
	preserveProtectionState(t)
	keepTunnel(t)
	recordRoutes(t)
	_, cfg, _ := protectedRaw(t, &SetupParams{ProtectConnection: true})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	connectionProtected.Store(true)
	protectedDirectAllowed.Store(false)
	for _, choice := range []struct {
		group, name string
		allowed     bool
	}{
		{"Old", "DIRECT", false},
		{globalProxyName, "DIRECT", true},
		{globalProxyName, "missing", true},
		{globalProxyName, "node", false},
	} {
		handleChangeProxy(&ChangeProxyParams{GroupName: choice.group, ProxyName: choice.name})
		if got := protectedDirectAllowed.Load(); got != choice.allowed {
			t.Fatalf("select %s/%s directAllowed=%t, want %t", choice.group, choice.name, got, choice.allowed)
		}
	}
}

func TestProtectedLeavingDirectClosesExistingConnections(t *testing.T) {
	preserveProtectionState(t)
	keepTunnel(t)
	recordRoutes(t)
	_, cfg, smart := protectedRaw(t, &SetupParams{ProtectConnection: true})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	connectionProtected.Store(true)
	handleChangeProxy(&ChangeProxyParams{GroupName: globalProxyName, ProxyName: "DIRECT"})
	tracker := newPipeTracker(t)
	result := handleChangeProxy(&ChangeProxyParams{GroupName: globalProxyName, ProxyName: smart})
	if result.Message != "" || !result.Changed || statistic.DefaultManager.Get(tracker.ID()) != nil || protectedDirectAllowed.Load() {
		t.Fatal("leaving Direct left a direct connection or permission alive")
	}
}

func TestProtectedUpdateCannotWeakenRouting(t *testing.T) {
	preserveProtectionState(t)
	connectionProtected.Store(true)
	mode, ipv6, route, device := tunnel.Direct, false, false, "OtherDevice"
	input := &UpdateParams{Mode: &mode, IPv6: &ipv6, Tun: &tunSchema{Enable: false, AutoRoute: &route, Device: &device}}
	got := preserveProtection(input)
	if *got.Mode != tunnel.Global || !*got.IPv6 || !got.Tun.Enable || !*got.Tun.AutoRoute || *got.Tun.Device != protectedTunDevice {
		t.Fatalf("unsafe protected update: %+v", got)
	}
	if *input.Mode != tunnel.Direct || input.Tun.Enable {
		t.Fatal("caller parameters changed")
	}
	connectionProtected.Store(false)
	if preserveProtection(input) != input {
		t.Fatal("unprotected settings were overridden")
	}
}

func TestProtectedDirectGuardStopsTcpAndUdpBeforeDial(t *testing.T) {
	preserveProtectionState(t)
	keepTunnel(t)
	connectionProtected.Store(true)
	protectedDirectAllowed.Store(false)
	metadata := &C.Metadata{Type: C.TUN, Host: "must-not-connect.invalid", DstPort: 443}
	for _, direct := range []*outbound.Direct{outbound.NewDirect(), outbound.NewCompatible(), outbound.NewDirectWithOption(outbound.DirectOption{Name: "alias"})} {
		if _, err := direct.DialContext(context.Background(), metadata); !errors.Is(err, errDirectProtected) {
			t.Fatalf("TCP %s: %v", direct.Name(), err)
		}
		if _, err := direct.ListenPacketContext(context.Background(), metadata); !errors.Is(err, errDirectProtected) {
			t.Fatalf("UDP %s: %v", direct.Name(), err)
		}
	}
	if err := guardDirectDial(&C.Metadata{Type: C.INNER}); err != nil {
		t.Fatalf("bootstrap blocked: %v", err)
	}
	protectedDirectAllowed.Store(true)
	if err := guardDirectDial(metadata); !errors.Is(err, errDirectProtected) {
		t.Fatal("an intent flag without a current Direct selection allowed traffic")
	}
	_, cfg, _ := protectedRaw(t, &SetupParams{ProtectConnection: true, AllowDirect: true, SelectedMap: map[string]string{globalProxyName: "DIRECT"}})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	if err := guardDirectDial(metadata); err != nil {
		t.Fatalf("explicit direct blocked: %v", err)
	}
}

func TestProtectedFailedRpcCannotPromoteCachedDirectToIntent(t *testing.T) {
	preserveProtectionState(t)
	keepTunnel(t)
	_, cfg, _ := protectedRaw(t, &SetupParams{ProtectConnection: true, AllowDirect: true, SelectedMap: map[string]string{globalProxyName: "DIRECT"}})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	connectionProtected.Store(true)
	protectedDirectAllowed.Store(false)
	result := handleChangeProxy(&ChangeProxyParams{GroupName: globalProxyName, ProxyName: "missing"})
	if result.Message == "" || protectedDirectAllowed.Load() {
		t.Fatal("a failed selection promoted cached Direct to explicit intent")
	}
}

func TestTunFailureReturnsItsCauseAndNeverRunning(t *testing.T) {
	preserveProtectionState(t)
	recordRoutes(t)
	previous := recreateTun
	recreateTun = func(LC.Tun, C.Tunnel) error { return errors.New("test TUN permission denied") }
	t.Cleanup(func() { recreateTun = previous })
	raw := config.DefaultRawConfig()
	raw.Tun.Enable = true
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	withCurrentConfig(t, cfg)
	err = handleStartListener()
	var methodErr *MethodError
	if !errors.As(err, &methodErr) || methodErr.Code != "tun_start_failed" || !strings.Contains(err.Error(), "permission denied") {
		t.Fatalf("start failure = %v", err)
	}
	if isRunning.Load() || tunReady.Load() || routeState().Running || routeState().TunReady {
		t.Fatalf("failed TUN reported running: %+v", routeState())
	}
}

func TestTunReadinessTravelsWithSuccessfulStartAndStop(t *testing.T) {
	preserveProtectionState(t)
	recordRoutes(t)
	previous := recreateTun
	recreateTun = func(LC.Tun, C.Tunnel) error { return nil }
	t.Cleanup(func() { recreateTun = previous })
	raw := config.DefaultRawConfig()
	raw.Tun.Enable = true
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	withCurrentConfig(t, cfg)
	if err := handleStartListener(); err != nil {
		t.Fatal(err)
	}
	if state := routeState(); !state.Running || !state.TunReady {
		t.Fatalf("successful TUN not acknowledged: %+v", state)
	}
	if err := updateConfig(&UpdateParams{Tun: &tunSchema{Enable: false}}); err != nil {
		t.Fatal(err)
	}
	if state := routeState(); !state.Running || state.TunReady {
		t.Fatalf("TUN disable update not acknowledged: %+v", state)
	}
	handleStopListener()
	if state := routeState(); state.Running || state.TunReady {
		t.Fatalf("stopped TUN still ready: %+v", state)
	}
}

func TestProtectionWireDefaultsAndFlags(t *testing.T) {
	var params SetupParams
	if err := json.Unmarshal([]byte(`{"protect-connection":true,"allow-direct":true}`), &params); err != nil || !params.ProtectConnection || !params.AllowDirect {
		t.Fatalf("flags not decoded: %+v %v", params, err)
	}
	var empty SetupParams
	if empty.ProtectConnection || empty.AllowDirect {
		t.Fatal("legacy callers unexpectedly protected")
	}
}
