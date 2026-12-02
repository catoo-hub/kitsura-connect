package core

import (
	"sync/atomic"

	"github.com/metacubex/mihomo/config"
)

var connectionProtected atomic.Bool
var tunReady atomic.Bool

const protectedTunDevice = "KitsuraConnect"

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
	protectProfile(raw)
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		return nil, err
	}
	return withPlatformLimits(cfg), nil
}

func protectProfile(raw *config.RawConfig) {
	raw.Tun.Enable = true
	raw.Tun.Device = protectedTunDevice
	raw.Tun.AutoRoute = true
}

func preserveProtection(params *UpdateParams) *UpdateParams {
	if !connectionProtected.Load() || params.Tun == nil {
		return params
	}
	copy := *params
	tun := *params.Tun
	enabled, device := true, protectedTunDevice
	tun.Enable, tun.AutoRoute, tun.Device = true, &enabled, &device
	copy.Tun = &tun
	return &copy
}
