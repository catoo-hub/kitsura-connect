import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/package.dart';
import 'package:fl_clash/common/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  test(
    'fork registers its own handlers and updates from its own repository',
    () {
      expect(appName, 'Kitsura Connect');
      expect(appUpdatesEnabled, isTrue);
      expect(repository, 'catoo-hub/kitsura-connect');
      expect(registeredProtocolSchemes, ['kitsura']);
      expect(protocolSchemes, containsAll(['kitsura', 'clash', 'flclash']));
      expect(appHelperService, 'KitsuraConnectHelperService');
      final installer = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();
      expect(installer, contains(r'\Kitsura\KitsuraConnect'));
      expect(installer, isNot(contains(r'\com.follow\clash')));
      expect(
        File('windows/runner/Runner.rc').readAsStringSync(),
        contains('"ProductName", "KitsuraConnect"'),
      );
      expect(
        File('services/helper/src/service/windows.rs').readAsStringSync(),
        contains('SERVICE_NAME: &str = "$appHelperService"'),
      );
    },
  );

  test('subscription requests advertise the Mihomo format', () {
    final package = PackageInfo(
      appName: appName,
      packageName: 'io.kitsura.connect',
      version: '0.1.0',
      buildNumber: '1',
    );
    expect(
      package.ua,
      'clash-verge/v0.1.0 kitsura-connect/v0.1.0 Platform/${Platform.operatingSystem}',
    );
  });
}
