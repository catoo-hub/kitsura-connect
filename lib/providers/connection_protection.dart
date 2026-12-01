import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final connectionProtectionEnabledProvider = Provider<bool>((ref) {
  return system.isWindows &&
      !ref.watch(safeModeProvider) &&
      ref.watch(
        patchClashConfigProvider.select((config) => config.tun.enable),
      ) &&
      ref.watch(
        networkSettingProvider.select((config) => config.connectionProtection),
      );
});

final connectionGuardProvider =
    NotifierProvider<ConnectionGuard, ConnectionGuardState>(
      ConnectionGuard.new,
    );

class ConnectionGuard extends Notifier<ConnectionGuardState> {
  @override
  ConnectionGuardState build() => const ConnectionGuardState();

  void update(ConnectionGuardState value) => state = value;
}
