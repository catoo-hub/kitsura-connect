@TestOn('windows')
library;

import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/connection_protection.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Setup extends SetupAction {
  final List<String> events;
  _Setup(this.events);
  bool failStart = false;
  bool failStop = false;
  Completer<void>? startGate;

  @override
  Future<AuthorizeCode> authorizeCore() async => AuthorizeCode.none;

  @override
  void resetCoreTraffic() {}

  @override
  Future<void> setCoreRunning(bool running) async {
    events.add(running ? 'start' : 'stop');
    if (!running && failStop) throw StateError('stop failed');
    if (running) {
      await startGate?.future;
      if (failStart) throw StateError('TUN failed');
    }
  }

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    events.add('profile');
    await preloadInvoke?.call();
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _Setup setup;
  late _Core core;
  late List<String> events;
  late ConnectionGuardState guard;
  Completer<VpnOptions>? pendingOptions;

  setUp(() {
    events = [];
    pendingOptions = null;
    guard = const ConnectionGuardState();
    setup = _Setup(events);
    core = _Core();
    when(() => core.prepareConnectionGuard()).thenAnswer((_) async {
      events.add('arm');
      return guard = const ConnectionGuardState(armed: true);
    });
    when(() => core.refreshConnectionGuard()).thenAnswer((_) async {
      events.add('refresh');
      return guard = const ConnectionGuardState(
        armed: true,
        interfaceReady: true,
      );
    });
    when(() => core.connectionGuardStatus()).thenAnswer((_) async => guard);
    when(() => core.releaseConnectionGuard()).thenAnswer((_) async {
      events.add('release');
      return guard = const ConnectionGuardState();
    });
    container = ProviderContainer(
      overrides: [
        setupActionProvider.overrideWith(() => setup),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        connectionProtectionEnabledProvider.overrideWithValue(true),
        initProvider.overrideWithBuild((_, _) => true),
        appVisibleProvider.overrideWithBuild((_, _) => false),
        vpnOptionsProvider.overrideWith(
          (_) async => pendingOptions != null
              ? pendingOptions!.future
              : const VpnOptions(
                  enable: true,
                  port: 7890,
                  ipv6: true,
                  dnsHijacking: true,
                  accessControlProps: AccessControlProps(),
                  allowBypass: false,
                  systemProxy: false,
                  bypassDomain: [],
                  stack: 'mixed',
                ),
        ),
      ],
    );
    globalState.container = container;
    container.read(setupActionProvider.notifier);
  });

  tearDown(() async {
    setup.startGate = null;
    setup.failStop = false;
    await setup.setRunning(false);
    container.dispose();
  });

  test(
    'protected start arms before TUN and checks adapter after start',
    () async {
      expect(await setup.setRunning(true), isTrue);
      expect(events, ['profile', 'arm', 'start', 'refresh']);
      expect(container.read(connectionGuardProvider).interfaceReady, isTrue);
      await setup.setRunning(false);
      expect(guard.armed, isTrue);
      verifyNever(() => core.releaseConnectionGuard());
      await setup.disconnect();
      expect(events.last, 'release');
      expect(guard.armed, isFalse);
    },
  );

  test('failed TUN leaves guard armed until explicit disconnect', () async {
    setup.failStart = true;
    expect(await setup.setRunning(true), isFalse);
    expect(guard.armed, isTrue);
    expect(container.read(isStartProvider), isFalse);
    verifyNever(() => core.releaseConnectionGuard());
    await setup.disconnect();
    expect(guard.armed, isFalse);
  });

  test(
    'manual stop error does not restore connected UI after unblocking',
    () async {
      await setup.setRunning(true);
      setup.failStop = true;
      await expectLater(setup.disconnect(), throwsStateError);
      expect(container.read(isStartProvider), isFalse);
      expect(guard.armed, isFalse);
    },
  );

  test(
    'a stop during delayed start wins and releases after listener stops',
    () async {
      final gate = setup.startGate = Completer<void>();
      final start = setup.setRunning(true);
      await pumpEventQueue();
      final stop = setup.disconnect();
      gate.complete();
      await Future.wait([start, stop]);
      expect(events.last, 'release');
      expect(guard.armed, isFalse);
      expect(container.read(isStartProvider), isFalse);
    },
  );

  test(
    'explicit exit prevents a waiting start from re-arming protection',
    () async {
      final options = pendingOptions = Completer<VpnOptions>();
      final start = setup.setRunning(true);
      await pumpEventQueue();
      await setup.prepareExit();
      options.complete(
        const VpnOptions(
          enable: true,
          port: 7890,
          ipv6: true,
          dnsHijacking: true,
          accessControlProps: AccessControlProps(),
          allowBypass: false,
          systemProxy: false,
          bypassDomain: [],
          stack: 'mixed',
        ),
      );
      await start;
      expect(events, ['profile', 'release']);
      expect(guard.armed, isFalse);
      expect(container.read(isStartProvider), isFalse);
    },
  );
}
