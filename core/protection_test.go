package core

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func preserveProtectionState(t *testing.T) {
	t.Helper()
	protected, ready, running := connectionProtected.Load(), tunReady.Load(), isRunning.Load()
	t.Cleanup(func() {
		connectionProtected.Store(protected)
		tunReady.Store(ready)
		isRunning.Store(running)
	})
}

const protectedProfile = `mode: rule
ipv6: false
dns:
  enable: true
  nameserver: [system://]
  nameserver-policy: {"+.example.test": 8.8.8.8}
  fallback: [9.9.9.9]
  fallback-filter: {geoip: false}
  direct-nameserver: [8.8.4.4]
proxies:
  - {name: node, type: socks5, server: 127.0.0.1, port: 1, udp: false}
  - {name: direct-alias, type: direct}
profile: {store-selected: true}
proxy-groups:
  - {name: PROXY, type: select, hidden: true, proxies: [Blocked]}
  - {name: Regular, type: fallback, hidden: true, proxies: [node]}
  - {name: Blocked, type: select, proxies: [Regular, node], icon: 'data:image/png;base64,AA=='}
  - {name: YouTube, type: select, proxies: [Blocked, DIRECT]}
  - {name: Discord, type: select, proxies: [Blocked, DIRECT]}
  - {name: Telegram, type: select, proxies: [Blocked, DIRECT]}
  - {name: Games, type: select, proxies: [DIRECT, node]}
  - {name: Local, type: select, proxies: [DIRECT, node]}
  - {name: Other, type: select, proxies: [Blocked, DIRECT]}
rule-providers:
  blocked:
    type: inline
    behavior: domain
    payload: [blocked.example.test]
sub-rules:
  local: ["MATCH,Local"]
rules:
  - RULE-SET,blocked,Blocked
  - DOMAIN-SUFFIX,game.example.test,Games
  - DOMAIN-SUFFIX,local.example.test,Local
  - MATCH,Other
tun:
  enable: false
  auto-route: false
  device: ProfileDevice
  strict-route: false
  dns-mode: disabled
  route-address: [10.0.0.0/8]
  route-exclude-address: [203.0.113.0/24]
  include-interface: [Ethernet]
  exclude-interface: [Wi-Fi]
  include-uid: [1]
  exclude-src-port: [443]
  exclude-dst-port: [443]
`

func TestProtectedProfilePreservesRoutingGroupsAndDns(t *testing.T) {
	raw, err := unmarshalRawConfig([]byte(protectedProfile))
	if err != nil {
		t.Fatal(err)
	}
	expected, err := unmarshalRawConfig([]byte(protectedProfile))
	if err != nil {
		t.Fatal(err)
	}
	expected.Tun.Enable, expected.Tun.AutoRoute, expected.Tun.Device = true, true, protectedTunDevice
	protectProfile(raw)
	if !reflect.DeepEqual(raw, expected) {
		t.Fatal("protection changed profile fields beyond the managed TUN requirements")
	}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.General.Mode != tunnel.Rule || !cfg.Profile.StoreSelected || len(cfg.Rules) != 4 {
		t.Fatal("profile routing or saved selection policy changed")
	}
	if !isBuiltInGlobal(cfg.Proxies[globalProxyName]) {
		t.Fatal("protection replaced the built-in GLOBAL with its own selector")
	}
	for _, name := range []string{"Games", "Local"} {
		if selected := cfg.Proxies[name].Adapter().(pickableGroup).Now(); selected != "DIRECT" {
			t.Fatalf("%s route = %q, want DIRECT", name, selected)
		}
	}
	for _, group := range raw.ProxyGroup {
		name := group["name"].(string)
		data, err := groupView(cfg.Proxies[name])
		if err != nil {
			t.Fatal(err)
		}
		var view struct{ Hidden bool }
		if err := json.Unmarshal(data, &view); err != nil {
			t.Fatal(err)
		}
		if view.Hidden != (group["hidden"] == true) {
			t.Fatalf("%s visibility changed", name)
		}
	}
}

func TestProtectedConfigDoesNotRewriteSubscription(t *testing.T) {
	path := writeBaseProfile(t, protectedProfile)
	if _, err := loadProtectedConfig(&SetupParams{ProtectConnection: true}, path); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(path)
	if err != nil || string(got) != protectedProfile {
		t.Fatalf("subscription modified: %v", err)
	}
}

func TestProtectedBaseKeepsTheEffectiveProfileOverlay(t *testing.T) {
	path := writeBaseProfile(t, baseProfile)
	params := &SetupParams{
		ProtectConnection: true,
		Base:              &SetupBase{Path: path, Overlay: `{"mode":"direct","ipv6":false,"tun":{"enable":false},"rules":["MATCH,DIRECT"]}`},
	}
	cfg, err := loadProtectedConfig(params, filepath.Join(t.TempDir(), "config.yaml"))
	if err != nil {
		t.Fatal(err)
	}
	baseline, err := loadConfigWithBase(params.Base, filepath.Join(t.TempDir(), "config.yaml"))
	if err != nil {
		t.Fatal(err)
	}
	if cfg.General.Mode != tunnel.Direct || cfg.General.IPv6 || !cfg.General.Tun.Enable || cfg.General.Tun.Device != protectedTunDevice || !reflect.DeepEqual(cfg.Rules, baseline.Rules) {
		t.Fatalf("profile overlay changed: %+v", cfg.General)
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

func TestProtectedGroupsAllowDirectWithoutAffectingOtherConnections(t *testing.T) {
	preserveProtectionState(t)
	keepTunnel(t)
	recordRoutes(t)
	path := writeBaseProfile(t, protectedProfile)
	cfg, err := loadProtectedConfig(&SetupParams{ProtectConnection: true}, path)
	if err != nil {
		t.Fatal(err)
	}
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	connectionProtected.Store(true)
	patchSelectGroup(map[string]string{"Games": "node", "Local": "DIRECT"})
	tracker := newPipeTracker(t)
	result := handleChangeProxy(&ChangeProxyParams{GroupName: "Games", ProxyName: "DIRECT"})
	if result.Message != "" || !result.Changed || cfg.Proxies["Games"].Adapter().(pickableGroup).Now() != "DIRECT" {
		t.Fatalf("direct category selection failed: %+v", result)
	}
	if statistic.DefaultManager.Get(tracker.ID()) == nil {
		t.Fatal("changing a category closed an unrelated connection")
	}
	result = handleChangeProxy(&ChangeProxyParams{GroupName: "Games", ProxyName: "missing"})
	if result.Message == "" || cfg.Proxies["Games"].Adapter().(pickableGroup).Now() != "DIRECT" {
		t.Fatal("failed category selection changed its existing direct route")
	}
}

func TestProtectedUpdateKeepsOnlyManagedTunRequirements(t *testing.T) {
	preserveProtectionState(t)
	connectionProtected.Store(true)
	mode, ipv6, route, device := tunnel.Direct, false, false, "OtherDevice"
	input := &UpdateParams{Mode: &mode, IPv6: &ipv6, Tun: &tunSchema{Enable: false, AutoRoute: &route, Device: &device}}
	got := preserveProtection(input)
	if *got.Mode != tunnel.Direct || *got.IPv6 || !got.Tun.Enable || !*got.Tun.AutoRoute || *got.Tun.Device != protectedTunDevice {
		t.Fatalf("unexpected protected update: %+v", got)
	}
	if input.Tun.Enable || *input.Tun.AutoRoute || *input.Tun.Device != "OtherDevice" {
		t.Fatal("caller parameters changed")
	}
	connectionProtected.Store(false)
	if preserveProtection(input) != input {
		t.Fatal("unprotected settings were overridden")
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
	if err := json.Unmarshal([]byte(`{"protect-connection":true}`), &params); err != nil || !params.ProtectConnection {
		t.Fatalf("flag not decoded: %+v %v", params, err)
	}
	var empty SetupParams
	if empty.ProtectConnection {
		t.Fatal("legacy callers unexpectedly protected")
	}
}
