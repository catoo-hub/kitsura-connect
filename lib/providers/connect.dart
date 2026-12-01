import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/connect.g.dart';

Duration? _noRetry(int retryCount, Object error) => null;

@Riverpod(retry: _noRetry)
class ConnectReady extends _$ConnectReady {
  @override
  Future<bool> build(SupportPlatform platform) async {
    final running = ref.watch(isStartProvider);
    final safeMode = ref.watch(safeModeProvider);
    final suspended = ref.watch(suspendProvider);
    final core = ref.watch(coreStatusProvider);
    final route = ref.watch(routeTrackerProvider);
    if (!running ||
        safeMode ||
        suspended ||
        core != CoreStatus.connected ||
        !route.synced ||
        !route.live ||
        !route.proxied) {
      return false;
    }
    if (platform != SupportPlatform.Android) return true;
    ref.listen(runTimeProvider, (_, _) {
      if (!state.isLoading && state.value != true) ref.invalidateSelf();
    });
    // Android acknowledges the start request before VPN permission and setup.
    return await ref.read(setupActionProvider.notifier).serviceStartTime() !=
        null;
  }
}
