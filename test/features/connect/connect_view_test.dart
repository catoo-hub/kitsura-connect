import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connect/connect.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

class _StaticProbe extends OutboundIpProbe {
  @override
  RoutedProbeState<String, IpInfo> build() => const RoutedProbeState({
    routedOutbound: ProbeEntry(
      phase: ProbePhase.fresh,
      value: IpInfo(ip: '203.0.113.42', countryCode: 'DE'),
    ),
  });

  @override
  void watch(String target) {}

  @override
  void unwatch(String target) {}
}

class _WaitingSetup extends SetupAction {
  DateTime? started;

  @override
  void build() {}

  @override
  Future<DateTime?> serviceStartTime() async => started;
}

const _groups = [
  Group(
    name: 'Streaming',
    type: GroupType.Selector,
    hidden: false,
    now: 'France',
    all: [Proxy(name: 'France', type: 'ss')],
  ),
  Group(
    name: 'Kitsura',
    type: GroupType.Selector,
    hidden: false,
    now: 'Smart',
    all: [Proxy(name: 'Smart', type: 'URLTest')],
  ),
  Group(
    name: 'Smart',
    type: GroupType.URLTest,
    hidden: false,
    now: 'Germany',
    all: [Proxy(name: 'Germany', type: 'ss')],
  ),
];

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(
          () => TestProfiles([
            const Profile(
              id: 1,
              label: 'Subscription',
              autoUpdateDuration: Duration.zero,
            ),
          ]),
        ),
        currentProfileIdProvider.overrideWithBuild((_, _) => 1),
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(proxied: true, synced: true, live: true),
        ),
        safeModeProvider.overrideWithValue(false),
        runTimeProvider.overrideWithBuild((_, _) => 1000),
        suspendProvider.overrideWithValue(false),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        setupActionProvider.overrideWith(_WaitingSetup.new),
        outboundIpProbeProvider.overrideWith(_StaticProbe.new),
        groupsProvider.overrideWithBuild((_, _) => _groups),
        activeRulesProvider.overrideWith(
          (_) async => RuleTable.fromJson({
            'rules': [
              {'type': 'Match', 'payload': '', 'target': 'Kitsura'},
            ],
          }),
        ),
        mitmModulesToAgreeProvider.overrideWith((_) => []),
        navigationItemsStateProvider.overrideWithValue(
          NavigationItemsState(
            value: [
              NavigationItem(
                glyph: AppGlyphs.dashboard,
                label: PageLabel.dashboard,
                builder: (_) =>
                    const ConnectView(platform: SupportPlatform.Android),
              ),
              NavigationItem(
                glyph: AppGlyphs.profiles,
                label: PageLabel.profiles,
                builder: (_) => const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  testWidgets('Connect settings expose TLS and tools without legacy panels', (
    tester,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: ConnectView()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('TLS Fragment'), findsOneWidget);
    expect(find.text('Advanced configuration'), findsOneWidget);
    expect(find.text('Dashboard'), findsNothing);
    expect(find.byTooltip('Edit dashboard'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the compact home keeps the connection footer above its dock', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = const Size(520, 720);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(NavigationDock), findsOneWidget);
    expect(
      tester.getBottomRight(find.byType(ConnectPanel)).dy,
      lessThan(tester.getTopLeft(find.byType(NavigationDock)).dy),
    );
    expect(find.text('Disconnect').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'native readiness gates the view and uses the actual MATCH group',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(520, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: ConnectView(platform: SupportPlatform.Android),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('ON'), findsNothing);
      expect(find.text('203.0.113.42'), findsNothing);
      expect(find.text('Connecting…', findRichText: true), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      expect(
        tester.widget<ConnectPanel>(find.byType(ConnectPanel)).server,
        'Germany',
      );

      final native =
          container.read(setupActionProvider.notifier) as _WaitingSetup;
      native.started = DateTime.utc(2026, 1, 1);
      container.read(runTimeProvider.notifier).value = 2000;
      await tester.pump();
      await tester.pump();
      expect(find.text('ON'), findsOneWidget);
      expect(find.text('203.0.113.42'), findsOneWidget);
      expect(find.text('Germany', findRichText: true), findsOneWidget);
      expect(find.text('France', findRichText: true), findsNothing);

      container.read(runTimeProvider.notifier).value = null;
      await tester.pump();
      expect(find.text('OFF'), findsOneWidget);
      expect(find.text('203.0.113.42'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
