package core

import (
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"strings"
	"sync/atomic"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

func loadProtectedConfig(params *SetupParams, path string) (*config.Config, error) {
	var raw *config.RawConfig
	if params.Base != nil {
		document, err := mergeProfileBase(params.Base)
		if err != nil {
			return nil, err
		}
		raw = config.DefaultRawConfig()
		if err := document.Decode(raw); err != nil {
			return nil, err
		}
		if err := writeConfigDocument(path, document); err != nil {
			return nil, err
		}
	} else {
		var err error
		raw, err = readRawConfig(path)
		if err != nil {
			return nil, err
		}
	}
	protectProfile(raw, params)
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		return nil, err
	}
	return withPlatformLimits(cfg), nil
}

var connectionProtected atomic.Bool
var protectedDirectAllowed atomic.Bool
var tunReady atomic.Bool

var errDirectProtected = errors.New("direct traffic is blocked; select Direct location explicitly")

func init() {
	outbound.DirectDialGuard = newDirectGuard
}

func guardDirectDial(metadata *C.Metadata) error {
	if !connectionProtected.Load() || metadata.Type == C.INNER {
		return nil
	}
	if !protectedDirectAllowed.Load() {
		return errDirectProtected
	}
	selectMu.Lock()
	defer selectMu.Unlock()
	selector, err := selectableGroup(globalProxyName)
	if err == nil && protectedDirectAllowed.Load() && selector.Now() == "DIRECT" {
		return nil
	}
	return errDirectProtected
}

const protectedExcludedTypes = "Direct|Compatible|Pass|PassRule|Rematch|Dns|Reject|RejectDrop"
const protectedTunDevice = "KitsuraConnect"

func protectedLeaf(kind string) bool {
	for _, excluded := range strings.Split(protectedExcludedTypes, "|") {
		if strings.EqualFold(kind, excluded) {
			return false
		}
	}
	return true
}

func protectProfile(raw *config.RawConfig, params *SetupParams) string {
	names := []string{}
	used := map[string]bool{}
	for _, proxy := range raw.Proxy {
		name, _ := proxy["name"].(string)
		kind, _ := proxy["type"].(string)
		used[name] = true
		if name != "" && protectedLeaf(kind) {
			names = append(names, name)
		}
	}
	groups := []map[string]any{}
	for _, group := range raw.ProxyGroup {
		name, _ := group["name"].(string)
		used[name] = true
		if name != globalProxyName {
			groups = append(groups, group)
		}
	}
	smart := "🧠Smart"
	for suffix := 2; used[smart]; suffix++ {
		smart = fmt.Sprintf("🧠Smart %d", suffix)
	}
	providers := []string{}
	for name := range raw.ProxyProvider {
		providers = append(providers, name)
	}
	slices.Sort(providers)
	smartNames := names
	if len(names) == 0 && len(providers) == 0 {
		smartNames = []string{"REJECT"}
	}
	selected := params.SelectedMap[globalProxyName]
	if selected == "DIRECT" && !params.AllowDirect || selected == "" {
		selected = smart
	}
	positions := map[string]int{}
	for _, name := range providers {
		positions[name] = len(names) + 1
	}
	raw.ProxyGroup = append(groups,
		map[string]any{
			"name": smart, "type": "url-test", "proxies": smartNames, "use": providers,
			"url": C.DefaultTestURL, "interval": 300, "tolerance": 50, "lazy": false,
			"exclude-type": protectedExcludedTypes, "empty-fallback": "REJECT",
		},
		map[string]any{
			"name": globalProxyName, "type": "select",
			"proxies": append(append([]string{smart}, names...), "DIRECT"),
			"use":     providers, "use-position": positions,
			"default-selected": selected, "empty-fallback": "REJECT",
		},
	)
	raw.Mode = tunnel.Global
	raw.Rule = []string{"MATCH,GLOBAL", "MATCH,REJECT"}
	raw.SubRules = nil
	raw.RuleProvider = nil
	raw.Profile.StoreSelected = false
	raw.IPv6 = true
	raw.Interface = ""
	raw.Listeners = nil
	raw.Tunnels = nil
	raw.IPTables = config.RawIPTables{}
	raw.ShadowSocksConfig = ""
	raw.VmessConfig = ""
	raw.TuicServer.Enable = false
	raw.NTP.Enable = false
	previousTun := raw.Tun
	raw.Tun = config.DefaultRawConfig().Tun
	raw.Tun.Enable = true
	raw.Tun.Device = protectedTunDevice
	raw.Tun.Stack = previousTun.Stack
	raw.Tun.MTU = previousTun.MTU
	raw.Tun.StrictRoute = true
	raw.Tun.DNSHijack = []string{"any:53", "tcp://any:53", "[::]:53", "tcp://[::]:53"}
	raw.Tun.RouteAddress = []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0"), netip.MustParsePrefix("::/0")}
	raw.DNS = config.RawDNS{
		Enable: true, IPv6: true, EnhancedMode: C.DNSFakeIP,
		FakeIPRange: "198.18.0.1/16", FakeIPRange6: "fc00::/18",
		FakeIPFilterMode: C.FilterBlackList, FakeIPTTL: 1,
		NameServer:            []string{"https://1.1.1.1/dns-query#GLOBAL", "https://1.0.0.1/dns-query#GLOBAL"},
		DefaultNameserver:     []string{"https://1.1.1.1/dns-query", "https://1.0.0.1/dns-query"},
		ProxyServerNameserver: []string{"https://1.1.1.1/dns-query", "https://1.0.0.1/dns-query"},
	}
	return smart
}

func preserveProtection(params *UpdateParams) *UpdateParams {
	if !connectionProtected.Load() {
		return params
	}
	copy := *params
	mode, ipv6 := tunnel.Global, true
	copy.Mode, copy.IPv6 = &mode, &ipv6
	if params.Tun != nil {
		tun := *params.Tun
		enabled := true
		device := protectedTunDevice
		tun.Enable, tun.AutoRoute = true, &enabled
		tun.Device = &device
		copy.Tun = &tun
	}
	return &copy
}
