import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/providers/connection_protection.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/connect.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class _NativeSetup extends SetupAction {
  DateTime? started;
  Error? failure;
  int reads = 0;

  @override
  void build() {}

  @override
  Future<DateTime?> serviceStartTime() async {
    reads++;
    if (failure case final failure?) throw failure;
    return started;
  }
}

const _runningRoute = RouteState(
  proxied: true,
  tunReady: true,
  synced: true,
  live: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerFor({
    RouteState route = _runningRoute,
    bool safeMode = false,
    bool running = true,
    bool suspended = false,
    CoreStatus core = CoreStatus.connected,
    bool protected = false,
  }) {
    final container = ProviderContainer(
      overrides: [
        connectionProtectionEnabledProvider.overrideWithValue(protected),
        routeTrackerProvider.overrideWithBuild((_, _) => route),
        safeModeProvider.overrideWithValue(safeMode),
        runTimeProvider.overrideWithBuild((_, _) => running ? 1000 : null),
        suspendProvider.overrideWithValue(suspended),
        coreStatusProvider.overrideWithBuild((_, _) => core),
        setupActionProvider.overrideWith(_NativeSetup.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test(
    'optimistic run time alone cannot confirm a desktop connection',
    () async {
      final container = containerFor(route: const RouteState());
      final ready = connectReadyProvider(SupportPlatform.Windows);
      container.listen(ready, (_, _) {});
      expect(await container.read(ready.future), isFalse);

      container
          .read(routeTrackerProvider.notifier)
          .applySnapshot(
            const RouteSnapshot(
              coreEpoch: 1,
              routeVersion: 1,
              running: true,
              tunReady: true,
            ),
          );
      expect(await container.read(ready.future), isTrue);

      container
          .read(routeTrackerProvider.notifier)
          .applySnapshot(
            const RouteSnapshot(coreEpoch: 2, routeVersion: 2, running: false),
          );
      expect(await container.read(ready.future), isFalse);
    },
  );

  test('Windows requires both a live TUN and an armed ready guard', () async {
    final container = containerFor(protected: true);
    final ready = connectReadyProvider(SupportPlatform.Windows);
    container.listen(ready, (_, _) {});
    expect(await container.read(ready.future), isFalse);
    container
        .read(connectionGuardProvider.notifier)
        .update(const ConnectionGuardState(armed: true));
    expect(await container.read(ready.future), isFalse);
    container
        .read(connectionGuardProvider.notifier)
        .update(const ConnectionGuardState(armed: true, interfaceReady: true));
    expect(await container.read(ready.future), isTrue);
    container
        .read(routeTrackerProvider.notifier)
        .applySnapshot(
          const RouteSnapshot(coreEpoch: 1, routeVersion: 2, running: true),
        );
    expect(await container.read(ready.future), isFalse);
  });

  test(
    'safe mode cannot claim a connection from simulated route state',
    () async {
      final container = containerFor(safeMode: true);
      final ready = connectReadyProvider(SupportPlatform.Windows);
      container.listen(ready, (_, _) {});
      expect(await container.read(ready.future), isFalse);
    },
  );

  test('stopped, suspended and lost-core sessions are not connected', () async {
    for (final container in [
      containerFor(running: false),
      containerFor(suspended: true),
      containerFor(core: CoreStatus.disconnected),
      containerFor(route: _runningRoute.copyWith(live: false)),
    ]) {
      final ready = connectReadyProvider(SupportPlatform.Windows);
      container.listen(ready, (_, _) {});
      expect(await container.read(ready.future), isFalse);
    }
  });

  test(
    'Android waits for native runtime after listener acknowledgement',
    () async {
      final container = containerFor();
      final ready = connectReadyProvider(SupportPlatform.Android);
      container.listen(ready, (_, _) {});
      final native =
          container.read(setupActionProvider.notifier) as _NativeSetup;
      expect(await container.read(ready.future), isFalse);

      native.started = DateTime.utc(2026, 1, 1);
      container.read(runTimeProvider.notifier).value = 2000;
      expect(await container.read(ready.future), isTrue);
      expect(native.reads, 2);

      container.read(runTimeProvider.notifier).value = 3000;
      expect(await container.read(ready.future), isTrue);
      expect(native.reads, 2);

      container.read(runTimeProvider.notifier).value = null;
      expect(await container.read(ready.future), isFalse);
    },
  );

  test(
    'Android native query failure cannot become connected and can retry',
    () async {
      final container = containerFor();
      final ready = connectReadyProvider(SupportPlatform.Android);
      final native =
          container.read(setupActionProvider.notifier) as _NativeSetup;
      native.failure = StateError('service unavailable');
      container.listen(ready, (_, _) {});
      await expectLater(container.read(ready.future), throwsStateError);
      expect(container.read(ready).asData?.value, isNot(true));

      native.failure = null;
      native.started = DateTime.utc(2026, 1, 1);
      container.read(runTimeProvider.notifier).value = 2000;
      expect(await container.read(ready.future), isTrue);
    },
  );
}
