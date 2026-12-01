import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/core.dart';
import 'package:flutter/foundation.dart';

import 'desktop/helper_client.dart';
import 'desktop/launcher.dart';
import 'desktop/lifecycle.dart';
import 'desktop/model.dart';
import 'desktop/rpc_client.dart';
import 'desktop/transport.dart';
import 'event.dart';
import 'interface.dart';
import 'method.dart';
import 'spill.dart';

class CoreService extends CoreHandlerInterface {
  static CoreService? _instance;

  final DesktopCoreLifecycleController _lifecycle;
  final CoreRpcChannel _rpcClient;
  final HelperClient _helper;
  final bool _protectionSupported;
  late final StreamSubscription<DesktopCoreFailure> _crashSubscription;
  Future<CoreLifecycleResult>? _closeOperation;
  final _guardScheduler = SerialTaskScheduler();
  int _guardIntent = 0;
  bool _guardWanted = false;

  factory CoreService() {
    return _instance ??= CoreService._create();
  }

  @visibleForTesting
  static void resetInstance() {
    _instance = null;
  }

  factory CoreService._create() {
    final address = system.isWindows ? windowsPipeName : unixSocketPath;
    final directLauncher = DirectCoreLauncher();

    final lifecycle = DesktopCoreLifecycle(
      transport: IpcCoreTransport(address: address),
      launcherResolver: HelperLauncherResolver(
        hasHelper: system.hasHelperService && !safeModeBuild,
        directLauncher: directLauncher,
        helperLauncher: HelperLauncher(helperClient),
        helperReady: () => helperClient.readiness(),
      ),
      verifyPeerPid: system.isWindows,
    );
    return CoreService._(
      lifecycle: lifecycle,
      rpcClient: CoreRpcClient(lifecycle.transport),
    );
  }

  @visibleForTesting
  CoreService.forTesting({
    required DesktopCoreLifecycleController lifecycle,
    required CoreRpcChannel rpcClient,
    HelperClient? helper,
    bool? protectionSupported,
  }) : this._(
         lifecycle: lifecycle,
         rpcClient: rpcClient,
         helper: helper,
         protectionSupported: protectionSupported,
       );

  CoreService._({
    required DesktopCoreLifecycleController lifecycle,
    required CoreRpcChannel rpcClient,
    HelperClient? helper,
    bool? protectionSupported,
  }) : _lifecycle = lifecycle,
       _helper = helper ?? helperClient,
       _protectionSupported =
           protectionSupported ?? (system.isWindows && !safeModeBuild),
       _rpcClient = rpcClient {
    _crashSubscription = _lifecycle.crashEvents.listen((failure) {
      commonPrint.log(
        'Core session lost: $failure',
        logLevel: LogLevel.warning,
      );
      coreEventManager.sendEvent(
        CoreEvent(
          type: CoreEventType.crash,
          data: coreSessionLostMessage(failure.cause, currentAppLocalizations),
        ),
      );
    });
  }

  @override
  Future<CoreLifecycleResult> start() => _lifecycle.start();

  @override
  Future<CoreLifecycleResult> restart() => _lifecycle.restart();

  @override
  Future<CoreLifecycleResult> stop() => _lifecycle.stop();

  @override
  Future<ConnectionGuardState> connectionGuardStatus() {
    if (!_protectionSupported) return super.connectionGuardStatus();
    return _helper.guardStatus();
  }

  String _guardSession() {
    final state = _lifecycle.state;
    if (state is DesktopCoreRunning &&
        state.session.owner == CoreProcessOwner.helper) {
      return state.session.sessionId;
    }
    throw MessageException(currentAppLocalizations.protectionRequiresHelper);
  }

  @override
  Future<ConnectionGuardState> prepareConnectionGuard() {
    if (!_protectionSupported) return super.prepareConnectionGuard();
    final sessionId = _guardSession();
    _guardWanted = true;
    final intent = ++_guardIntent;
    return _guardScheduler.run(() => _changeGuard('arm', intent, sessionId));
  }

  @override
  Future<ConnectionGuardState> refreshConnectionGuard() {
    if (!_protectionSupported || !_guardWanted) {
      return connectionGuardStatus();
    }
    final sessionId = _guardSession();
    final intent = _guardIntent;
    return _guardScheduler.run(
      () => _changeGuard('refresh', intent, sessionId),
    );
  }

  @override
  Future<ConnectionGuardState> releaseConnectionGuard() {
    if (!_protectionSupported) return super.releaseConnectionGuard();
    _guardWanted = false;
    final intent = ++_guardIntent;
    return _guardScheduler.run(() => _changeGuard('disarm', intent, null));
  }

  Future<ConnectionGuardState> _changeGuard(
    String action,
    int intent,
    String? sessionId,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final current = await _helper.guardStatus();
      if (intent != _guardIntent) return current;
      try {
        return await _helper.updateGuard(
          action,
          sessionId: action == 'disarm' ? current.sessionId : sessionId,
          expectedRevision: current.revision,
        );
      } on HelperException catch (error) {
        if (attempt >= 2 ||
            !const [
              'guardRevisionMismatch',
              'transportError',
            ].contains(error.code)) {
          rethrow;
        }
      }
    }
  }

  @override
  Future<CoreLifecycleResult> close() {
    return _closeOperation ??= _close();
  }

  Future<CoreLifecycleResult> _close() async {
    try {
      return await _lifecycle.close();
    } finally {
      await _rpcClient.close();
      await _crashSubscription.cancel();
    }
  }

  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) {
    return _rpcClient.invoke(
      method: method,
      arguments: arguments,
      timeout: timeout,
      model: model,
    );
  }
}

final coreService = system.isDesktop ? CoreService() : null;
