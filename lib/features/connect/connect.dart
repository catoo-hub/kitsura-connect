import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/connect.dart';
import 'package:fl_clash/providers/connect_group.dart';
import 'package:fl_clash/providers/connection_protection.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/network.dart';
import 'package:fl_clash/views/profiles/add.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'world_map.dart';
import 'live_status.dart';
import 'pickers.dart';

const _unprotectedProxyTypes = {
  'direct',
  'compatible',
  'pass',
  'passrule',
  'rematch',
  'dns',
  'reject',
  'rejectdrop',
};

class ConnectView extends ConsumerStatefulWidget {
  const ConnectView({super.key, this.platform});

  final SupportPlatform? platform;

  @override
  ConsumerState<ConnectView> createState() => _ConnectViewState();
}

class _ConnectViewState extends ConsumerState<ConnectView> {
  late final OutboundIpProbe _probe;
  late final RouteTracker _routeTracker;
  late final ScrollController _scrollController;
  String? _probeTarget;
  bool _busy = false;
  bool _unblocking = false;

  @override
  void initState() {
    super.initState();
    _scrollController = sheetScrollController(context);
    _probe = ref.read(outboundIpProbeProvider.notifier);
    _routeTracker = ref.read(routeTrackerProvider.notifier)..attach();
  }

  @override
  void dispose() {
    if (_probeTarget case final target?) _probe.unwatch(target);
    _routeTracker.detach();
    _scrollController.dispose();
    super.dispose();
  }

  void _watchIp(String? target) {
    if (_probeTarget == target) return;
    if (_probeTarget case final previous?) _probe.unwatch(previous);
    _probeTarget = target;
    if (target != null) _probe.watch(target);
  }

  Future<void> _unblock() async {
    if (_unblocking || _busy) return;
    setState(() => _unblocking = true);
    try {
      await globalState.safeRun(
        () => ref.read(setupActionProvider.notifier).disconnect(),
      );
    } finally {
      if (mounted) setState(() => _unblocking = false);
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(commonActionProvider.notifier).toggleRunning();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.appLocalizations;
    final running = ref.watch(isStartProvider);
    final suspended = ref.watch(suspendProvider);
    final safeMode = ref.watch(safeModeProvider);
    final platform = widget.platform ?? SupportPlatform.currentPlatform;
    final ready =
        ref.watch(connectReadyProvider(platform)).asData?.value ?? false;
    final profile = ref.watch(currentProfileProvider);
    final groups = ref.watch(currentGroupsStateProvider).value;
    final group = ref.watch(connectGroupProvider);
    final selected = group == null
        ? null
        : ref.watch(selectedProxyNameProvider(group.name));
    final resolved = group == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(group.name)).proxyName;
    final selectedType = ref.watch(
      groupsProvider.select((groups) {
        if (groups.any((group) => group.name == resolved)) return null;
        for (final group in groups) {
          for (final proxy in group.all) {
            if (proxy.name == resolved) return proxy.type.toLowerCase();
          }
        }
        return null;
      }),
    );
    final protected = ref.watch(connectionProtectionEnabledProvider);
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    final explicitDirect =
        resolved == directOutbound || !protected && mode == Mode.direct;
    final direct =
        explicitDirect ||
        selectedType == 'direct' ||
        selectedType == 'compatible';
    final allowDirect = ref.watch(
      networkSettingProvider.select((state) => state.directLocation),
    );
    final guard = ref.watch(connectionGuardProvider);
    final blocked = guard.armed && !ready;
    final selectedTarget = explicitDirect
        ? allowDirect
              ? directOutbound
              : null
        : selectedType != null && !_unprotectedProxyTypes.contains(selectedType)
        ? resolved
        : null;
    final ipTarget =
        running &&
            ready &&
            !suspended &&
            !safeMode &&
            selectedTarget?.isNotEmpty == true
        ? selectedTarget
        : null;
    _watchIp(ipTarget);
    final delay = group == null
        ? null
        : ref.watch(
            delayProvider(proxyName: group.name, testUrl: group.testUrl),
          );
    final entry = ref.watch(
      outboundIpProbeProvider.select(
        (state) => state.entryOf(ipTarget ?? routedOutbound),
      ),
    );
    final ip = ipTarget != null && entry.phase == ProbePhase.fresh
        ? entry.value
        : null;
    final hideIp = ref.watch(
      appSettingProvider.select((state) => state.hideIp),
    );
    final traffic = ref.watch(
      trafficsProvider.select((state) => state.list.safeLast(const Traffic())),
    );
    final automatic =
        group?.type == GroupType.URLTest ||
        groups.any(
          (group) => group.name == selected && group.type == GroupType.URLTest,
        );
    return Scaffold(
      title: appName,
      statusActions: const [LiveStatusButton()],
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.profiles,
          tooltip: text.profile,
          onPressed: () => showProfilesSheet(context),
        ),
        IconButtonData(
          glyph: AppGlyphs.settings,
          tooltip: text.settings,
          onPressed: () => showNestedSheet<void>(
            context,
            builder: (_) => _ConnectSettings(platform: platform),
          ),
        ),
      ],
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = EdgeInsets.fromLTRB(
            16,
            context.contentTopPadding,
            16,
            20 + context.bottomInset,
          );
          final scale = math.max(
            1.0,
            MediaQuery.textScalerOf(context).scale(1),
          );
          final height = math.max(
            420 * scale,
            constraints.maxHeight - padding.vertical,
          );
          return SingleChildScrollView(
            controller: _scrollController,
            padding: padding,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SizedBox(
                  height: math.min(height, 760 * scale),
                  child: ConnectPanel(
                    running: running,
                    ready: ready,
                    safeMode: safeMode,
                    suspended: suspended,
                    busy: _busy,
                    direct: direct,
                    blocked: blocked,
                    unblocking: _unblocking,
                    onUnblock: _unblock,
                    hasProfile: profile != null,
                    location: direct
                        ? text.directConnection
                        : group == null
                        ? text.proxies
                        : automatic || selected == null || selected.isEmpty
                        ? text.connectOptimalLocation
                        : selected,
                    server: resolved,
                    countryCode: ip?.countryCode,
                    ip: hideIp ? null : ip?.ip,
                    traffic: traffic,
                    delay: delay,
                    duration: ref.watch(runTimeProvider),
                    onToggle: _toggle,
                    onSelect: () => profile == null
                        ? showProfilesSheet(context)
                        : showProxiesSheet(context, groupName: group?.name),
                    importButton: AddProfileMenu(
                      builder: (open) => FilledButton(
                        onPressed: open,
                        child: Text(text.connectImportSubscription),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class ConnectPanel extends StatelessWidget {
  const ConnectPanel({
    super.key,
    required this.running,
    required this.ready,
    required this.busy,
    required this.hasProfile,
    required this.location,
    required this.onToggle,
    required this.onSelect,
    required this.importButton,
    this.suspended = false,
    this.safeMode = false,
    this.direct = false,
    this.blocked = false,
    this.unblocking = false,
    this.onUnblock,
    this.server,
    this.countryCode,
    this.ip,
    this.traffic = const Traffic(),
    this.delay,
    this.duration,
  });

  final bool running;
  final bool ready;
  final bool suspended;
  final bool safeMode;
  final bool direct;
  final bool blocked;
  final bool unblocking;
  final VoidCallback? onUnblock;
  final bool busy;
  final bool hasProfile;
  final String location;
  final String? server;
  final String? countryCode;
  final String? ip;
  final Traffic traffic;
  final int? delay;
  final int? duration;
  final VoidCallback onToggle;
  final VoidCallback onSelect;
  final Widget importButton;

  @override
  Widget build(BuildContext context) {
    final text = context.appLocalizations;
    final colors = context.colorScheme;
    final connected =
        running && ready && !safeMode && !suspended && !busy && !blocked;
    final starting = running && !ready && !safeMode && !suspended;
    final status = busy
        ? text.loading
        : running && suspended
        ? text.suspended
        : starting
        ? text.connecting
        : connected
        ? direct
              ? text.directConnection
              : text.connected
        : text.disconnected;
    final page = SurfaceLevel.page.colorOf(colors);
    final footerStyle = AppTextStyle.footnote.of(context);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text.connectServer,
          style: AppTextStyle.caption1
              .of(context)
              .copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        EmojiText(
          connected && !direct && server?.isNotEmpty == true ? server! : status,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: footerStyle,
        ),
        if (connected)
          Text(
            getTimeText(duration),
            style: footerStyle.copyWith(color: colors.onSurfaceVariant),
          ),
      ],
    );
    final action = FilledButton(
      onPressed: !hasProfile || busy || safeMode ? null : onToggle,
      style: ButtonStyle.from(
        backgroundColor: running
            ? const Color(0xFFFF494F)
            : const Color(0xFF0868F9),
        foregroundColor: const Color(0xFFFFFFFF),
        minimumSize: const Size(104, 44),
      ),
      child: Text(
        busy
            ? text.loading
            : running
            ? text.connectDisconnect
            : text.connectAction,
        textAlign: TextAlign.center,
      ),
    );
    return ClipRSuperellipse(
      borderRadius: AppRadius.xl,
      child: ColoredBox(
        color: page,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ConnectWorldMap(countryCode: connected ? countryCode : null),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: 180,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [page.withValues(alpha: 0), page],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 16,
                    right: 16,
                    left: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 6,
                      children: [
                        _Badge(
                          label: busy || starting || running && suspended
                              ? '•••'
                              : connected
                              ? direct
                                    ? text.directConnection
                                    : 'ON'
                              : 'OFF',
                          semanticLabel: status,
                          color: connected && !direct
                              ? const Color(0xFF19CD78)
                              : null,
                        ),
                        if (connected && ip != null)
                          Flexible(child: _Badge(label: ip!)),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 10,
                      children: [
                        if (!hasProfile) ...[
                          Text(
                            text.connectImportHint,
                            textAlign: TextAlign.center,
                            style: AppTextStyle.callout.of(context),
                          ),
                          importButton,
                        ] else ...[
                          if (connected && direct)
                            Text(
                              text.directConnectionDescription,
                              textAlign: TextAlign.center,
                              style: AppTextStyle.footnote.of(context),
                            ),
                          if (connected)
                            _Statistics(traffic: traffic, delay: delay),
                          PressSurface(
                            onPressed: busy ? null : onSelect,
                            fill: SurfaceLevel.card.colorOf(colors),
                            shape: AppShape.md,
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              spacing: 10,
                              children: [
                                const GlyphIcon(AppGlyphs.proxies, size: 20),
                                Expanded(
                                  child: EmojiText(
                                    location,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.callout.of(context),
                                  ),
                                ),
                                const GlyphIcon(
                                  AppGlyphs.chevronDown,
                                  size: 16,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (blocked)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Text(
                      text.protectionBlocked,
                      style: AppTextStyle.callout
                          .of(context)
                          .copyWith(color: colors.error),
                    ),
                    if (unblocking)
                      Semantics(
                        liveRegion: true,
                        child: SizedBox(
                          height: 40,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: 8,
                            children: [
                              const ActivityIndicator(size: 16),
                              Flexible(child: Text(text.loading)),
                            ],
                          ),
                        ),
                      )
                    else
                      TextButton(
                        onPressed: busy ? null : onUnblock,
                        child: Text(text.unblockInternet),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scale = MediaQuery.textScalerOf(context).scale(1);
                  return constraints.maxWidth / scale < 280
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [details, action],
                        )
                      : Row(
                          spacing: 12,
                          children: [
                            Expanded(child: details),
                            action,
                          ],
                        );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, this.semanticLabel, this.color});

  final String label;
  final String? semanticLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: ShapeDecoration(
        shape: AppShape.full,
        color: color ?? SurfaceLevel.card.colorOf(context.colorScheme),
      ),
      child: Text(
        label,
        semanticsLabel: semanticLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(
              color: color == null
                  ? context.colorScheme.onSurface
                  : const Color(0xFF052A18),
            ),
      ),
    );
  }
}

class _Statistics extends StatelessWidget {
  const _Statistics({required this.traffic, required this.delay});

  final Traffic traffic;
  final int? delay;

  @override
  Widget build(BuildContext context) {
    final text = context.appLocalizations;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: ShapeDecoration(
        shape: AppShape.md,
        color: SurfaceLevel.card.colorOf(context.colorScheme),
      ),
      child: Row(
        children: [
          _Metric(
            label: text.download,
            value: (traffic.down * 8 / 1000000).toStringAsFixed(1),
            unit: 'Mbps',
          ),
          _Metric(
            label: text.upload,
            value: (traffic.up * 8 / 1000000).toStringAsFixed(1),
            unit: 'Mbps',
          ),
          _Metric(
            label: text.delay,
            value: delay != null && delay! > 0 ? '$delay' : '—',
            unit: 'ms',
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.unit});

  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption2.of(context),
          ),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: AppTextStyle.title3.of(context, emphasized: true),
                ),
                TextSpan(
                  text: ' $unit',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _ConnectSettings extends ConsumerWidget {
  const _ConnectSettings({required this.platform});

  final SupportPlatform platform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.appLocalizations;
    return Scaffold(
      title: text.settings,
      body: ListView(
        padding: EdgeInsets.only(top: context.contentTopPadding, bottom: 24),
        children: [
          if (platform == SupportPlatform.Windows) ...[
            const TUNItem(),
            const ConnectionProtectionItem(),
          ],
          ConfigToggleItem(
            selector: appSettingProvider.select((state) => state.tlsFragment),
            title: (text) => text.tlsFragment,
            subtitle: (text) => text.tlsFragmentDescription,
            onChanged: (ref, value) => ref
                .read(appSettingProvider.notifier)
                .update((state) => state.copyWith(tlsFragment: value)),
          ),
          ListItem.open(
            leading: const GlyphIcon(AppGlyphs.settings),
            title: Text(text.advancedConfig),
            widget: const ToolsView(),
          ),
        ],
      ),
    );
  }
}
