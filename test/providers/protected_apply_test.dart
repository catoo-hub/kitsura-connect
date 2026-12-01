@TestOn('windows')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_profiles.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Setup extends SetupAction {
  final List<String> events;
  var listening = false;
  var reapplies = 0;

  _Setup(this.events);

  @override
  Future<AuthorizeCode> authorizeCore() async => AuthorizeCode.none;

  @override
  void resetCoreTraffic() {}

  @override
  Future<void> setCoreRunning(bool running) async {
    events.add(running ? 'start' : 'stop');
    listening = running;
  }

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    reapplies++;
  }
}

class _Proxies extends ProxiesAction {
  @override
  Future<void> updateGroups() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late Directory directory;
  late _Setup setup;
  late _Core core;
  late List<String> events;
  late ConnectionGuardState guard;
  late Completer<void> unprotectedEntered;
  Completer<void>? unprotectedGate;
  String? previousDigest;

  setUpAll(() {
    registerFallbackValue(
      const SetupParams(
        selectedMap: {},
        options: CoreOptions(testUrl: ''),
      ),
    );
    loadAppLocalizations(const Locale('en'));
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('protected_apply_test');
    await useAppPaths(directory);
    previousDigest = globalState.lastConfigMd5;
    globalState.lastConfigMd5 = null;
    globalState.packageInfo = PackageInfo(
      appName: 'Kitsura Connect',
      packageName: 'app.kitsura.connect',
      version: '0.0.0',
      buildNumber: '0',
    );
    events = [];
    guard = const ConnectionGuardState();
    unprotectedEntered = Completer<void>();
    unprotectedGate = null;
    setup = _Setup(events);
    core = _Core();
    when(() => core.prepareConnectionGuard()).thenAnswer((_) async {
      events.add('arm');
      return guard = ConnectionGuardState(
        armed: true,
        revision: guard.revision + 1,
      );
    });
    when(() => core.refreshConnectionGuard()).thenAnswer((_) async {
      events.add('refresh');
      return guard = ConnectionGuardState(
        armed: true,
        interfaceReady: setup.listening,
        revision: guard.revision + 1,
      );
    });
    when(() => core.connectionGuardStatus()).thenAnswer((_) async => guard);
    when(() => core.releaseConnectionGuard()).thenAnswer((_) async {
      events.add('release');
      return guard = ConnectionGuardState(revision: guard.revision + 1);
    });
    when(() => core.getExternalProviders()).thenAnswer((_) async => []);
    when(() => core.setupConfig(any())).thenAnswer((call) async {
      final params = call.positionalArguments.single as SetupParams;
      events.add('config:${params.protectConnection}');
      if (!params.protectConnection && unprotectedGate != null) {
        unprotectedEntered.complete();
        await unprotectedGate!.future;
      }
    });
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        currentProfileProvider.overrideWithValue(null),
        setupStateProvider.overrideWith(
          (_, _) => const SetupState(
            profileId: null,
            profileLastUpdateDate: null,
            profileType: ProfileType.file,
            rules: [],
            proxyGroups: [],
            addedRules: [],
            script: null,
            overrides: ProfileOverrides(),
          ),
        ),
        setupActionProvider.overrideWith(() => setup),
        proxiesActionProvider.overrideWith(_Proxies.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        patchClashConfigProvider.overrideWithBuild(
          (_, _) => const PatchClashConfig(tun: Tun(enable: true)),
        ),
        networkSettingProvider.overrideWithBuild(
          (_, _) => const NetworkProps(connectionProtection: true),
        ),
        initProvider.overrideWithBuild((_, _) => true),
        appVisibleProvider.overrideWithBuild((_, _) => false),
        vpnOptionsProvider.overrideWith(
          (_) async => const VpnOptions(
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
    expect(await setup.setRunning(true), isTrue);
    expect(guard.interfaceReady, isTrue);
    events.clear();
  });

  tearDown(() async {
    final gate = unprotectedGate;
    if (gate != null && !gate.isCompleted) gate.complete();
    await setup.disconnect();
    container.dispose();
    globalState.lastConfigMd5 = previousDigest;
    await directory.delete(recursive: true);
  });

  void setProtection(bool value) {
    container
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(connectionProtection: value));
  }

  test(
    'disabling protection retires TUN access before applying the config',
    () async {
      setProtection(false);
      unprotectedGate = Completer<void>();
      final apply = setup.applyProfile(force: true, silence: true);
      await unprotectedEntered.future.timeout(const Duration(seconds: 5));

      expect(setup.listening, isFalse);
      expect(guard.armed, isTrue);
      expect(guard.interfaceReady, isFalse);
      expect(events.indexOf('stop'), lessThan(events.indexOf('config:false')));
      expect(events.indexOf('arm'), lessThan(events.indexOf('config:false')));

      unprotectedGate!.complete();
      expect(await apply, isTrue);
      expect(setup.listening, isTrue);
      expect(guard.armed, isFalse);
      expect(events.last, 'release');
    },
  );

  test(
    're-enabling during a disabled apply stays blocked until protected config runs',
    () async {
      setProtection(false);
      unprotectedGate = Completer<void>();
      final apply = setup.applyProfile(force: true, silence: true);
      await unprotectedEntered.future.timeout(const Duration(seconds: 5));
      setProtection(true);
      unprotectedGate!.complete();
      await apply;

      expect(setup.listening, isFalse);
      expect(guard.armed, isTrue);
      expect(guard.interfaceReady, isFalse);
      expect(events, isNot(contains('release')));
      expect(setup.reapplies, 1);

      expect(await setup.applyProfile(force: true, silence: true), isTrue);
      expect(setup.listening, isTrue);
      expect(guard.armed, isTrue);
      expect(guard.interfaceReady, isTrue);
      expect(events.where((event) => event.startsWith('config:')), [
        'config:false',
        'config:true',
      ]);
    },
  );

  test(
    'disconnect during a pending apply cannot be undone by stale completion',
    () async {
      setProtection(false);
      unprotectedGate = Completer<void>();
      final apply = setup.applyProfile(force: true, silence: true);
      await unprotectedEntered.future.timeout(const Duration(seconds: 5));
      await setup.disconnect();
      final releasedAt = events.lastIndexOf('release');
      expect(releasedAt, greaterThanOrEqualTo(0));
      setProtection(true);
      unprotectedGate!.complete();
      await apply;

      expect(container.read(isStartProvider), isFalse);
      expect(setup.listening, isFalse);
      expect(guard.armed, isFalse);
      expect(events.skip(releasedAt + 1), isNot(contains('arm')));
      expect(events.skip(releasedAt + 1), isNot(contains('start')));
    },
  );
}
