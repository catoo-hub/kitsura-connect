import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/desktop/rpc_client.dart';
import 'package:fl_clash/core/service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'desktop/fakes.dart';

const _session = '0123456789abcdef0123456789abcdef';
const _result = CoreLifecycleResult(
  revision: 1,
  outcome: CoreLifecycleOutcome.applied,
);

final class _Lifecycle extends Mock implements DesktopCoreLifecycleController {}

final class _Rpc extends Mock implements CoreRpcChannel {}

void main() {
  late _GuardHarness harness;
  setUp(() => harness = _GuardHarness());
  tearDown(() => harness.close());

  test(
    'arm uses the running Helper lease and refresh uses its revision',
    () async {
      expect((await harness.service.prepareConnectionGuard()).armed, isTrue);
      final refreshed = await harness.service.refreshConnectionGuard();
      expect(refreshed.interfaceReady, isTrue);
      expect(harness.mutations.map((request) => request.path), [
        endsWith('/arm'),
        endsWith('/refresh'),
      ]);
      expect(harness.mutations.map((request) => request.data), [
        {'sessionId': _session, 'expectedRevision': 0},
        {'sessionId': _session, 'expectedRevision': 1},
      ]);
    },
  );

  test('requires a live Helper lease before any arm request', () {
    for (final state in <DesktopCoreState>[
      const DesktopCoreIdle(),
      harness.running(CoreProcessOwner.direct),
      const DesktopCoreClosed(1),
    ]) {
      harness.state = state;
      expect(
        () => harness.service.prepareConnectionGuard(),
        throwsA(isA<Exception>()),
      );
    }
    expect(harness.requests, isEmpty);
  });

  test(
    'a lost disarm response rereads revision and releases safely again',
    () async {
      await harness.service.prepareConnectionGuard();
      harness.requests.clear();
      var lost = false;
      harness.onRequest = (options) {
        final response = harness.respond(options);
        if (options.path.endsWith('/disarm') && !lost) {
          lost = true;
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return response;
      };
      final released = await harness.service.releaseConnectionGuard();
      expect(released.armed, isFalse);
      expect(harness.mutations.map((request) => request.data), [
        {'sessionId': _session, 'expectedRevision': 1},
        {'sessionId': null, 'expectedRevision': 2},
      ]);
    },
  );

  test(
    'revision conflicts retry from a fresh status and stay bounded',
    () async {
      harness.onRequest = (options) => options.method == 'POST'
          ? _json({
              'code': 'guardRevisionMismatch',
              'message': 'Revision changed',
            }, status: 409)
          : harness.respond(options);
      await expectLater(
        harness.service.prepareConnectionGuard(),
        throwsA(
          isA<HelperException>().having(
            (error) => error.code,
            'code',
            'guardRevisionMismatch',
          ),
        ),
      );
      expect(harness.mutations, hasLength(3));
      expect(
        harness.requests.where((request) => request.method == 'GET'),
        hasLength(3),
      );
    },
  );

  test(
    'a newer disarm supersedes an arm while its status is pending',
    () async {
      final statusRead = Completer<void>();
      final releaseStatus = Completer<void>();
      var first = true;
      harness.onRequest = (options) async {
        if (first) {
          first = false;
          statusRead.complete();
          await releaseStatus.future;
        }
        return harness.respond(options);
      };
      final arm = harness.service.prepareConnectionGuard();
      await statusRead.future;
      final disarm = harness.service.releaseConnectionGuard();
      releaseStatus.complete();
      await arm;
      expect((await disarm).armed, isFalse);
      expect(harness.mutations.map((request) => request.path), [
        endsWith('/disarm'),
      ]);
    },
  );

  test('a newer arm supersedes a pending disarm', () async {
    await harness.service.prepareConnectionGuard();
    harness.requests.clear();
    final statusRead = Completer<void>();
    final releaseStatus = Completer<void>();
    var first = true;
    harness.onRequest = (options) async {
      if (first) {
        first = false;
        statusRead.complete();
        await releaseStatus.future;
      }
      return harness.respond(options);
    };
    final disarm = harness.service.releaseConnectionGuard();
    await statusRead.future;
    final arm = harness.service.prepareConnectionGuard();
    releaseStatus.complete();
    await disarm;
    expect((await arm).armed, isTrue);
    expect(harness.mutations.map((request) => request.path), [
      endsWith('/arm'),
    ]);
  });

  test('an in-flight arm finishes before the latest disarm is sent', () async {
    final armSent = Completer<void>();
    final finishArm = Completer<void>();
    harness.onRequest = (options) async {
      if (options.path.endsWith('/arm')) {
        armSent.complete();
        await finishArm.future;
      }
      return harness.respond(options);
    };
    final arm = harness.service.prepareConnectionGuard();
    await armSent.future;
    final disarm = harness.service.releaseConnectionGuard();
    finishArm.complete();
    await arm;
    expect((await disarm).armed, isFalse);
    expect(harness.mutations.map((request) => request.path), [
      endsWith('/arm'),
      endsWith('/disarm'),
    ]);
    expect(harness.mutations.last.data, {
      'sessionId': _session,
      'expectedRevision': 1,
    });
  });

  test(
    'Core stop, crash and close never disarm the connection guard',
    () async {
      await harness.service.prepareConnectionGuard();
      harness.requests.clear();
      await harness.service.stop();
      harness.crashes.add(
        const DesktopCoreFailure(
          code: 'unexpected_disconnect',
          phase: DesktopCorePhase.running,
          revision: 2,
        ),
      );
      await pumpEventQueue();
      await harness.service.close();
      expect(harness.armed, isTrue);
      expect(harness.requests, isEmpty);
      verify(() => harness.lifecycle.stop()).called(1);
      verify(() => harness.lifecycle.close()).called(1);
    },
  );
}

final class _GuardHarness {
  final lifecycle = _Lifecycle();
  final rpc = _Rpc();
  final crashes = StreamController<DesktopCoreFailure>.broadcast();
  final requests = <RequestOptions>[];
  late final CoreService service;
  late DesktopCoreState state;
  FutureOr<ResponseBody> Function(RequestOptions)? onRequest;
  var armed = false;
  var ready = false;
  var revision = 0;
  String? session;

  _GuardHarness() {
    state = running(CoreProcessOwner.helper);
    when(() => lifecycle.state).thenAnswer((_) => state);
    when(() => lifecycle.crashEvents).thenAnswer((_) => crashes.stream);
    when(() => lifecycle.stop()).thenAnswer((_) async => _result);
    when(() => lifecycle.close()).thenAnswer((_) async => _result);
    when(() => rpc.close()).thenAnswer((_) async {});
    final dio = Dio()
      ..httpClientAdapter = _GuardAdapter((request) {
        requests.add(request);
        return onRequest?.call(request) ?? respond(request);
      });
    service = CoreService.forTesting(
      lifecycle: lifecycle,
      rpcClient: rpc,
      helper: HelperClient(dio: dio, baseUrl: 'http://helper.invalid'),
      protectionSupported: true,
    );
  }

  Iterable<RequestOptions> get mutations =>
      requests.where((request) => request.method == 'POST');

  DesktopCoreRunning running(CoreProcessOwner owner) => DesktopCoreRunning(
    DesktopCoreSession(
      sessionId: _session,
      lease: FakeProcessLease(owner: owner, pid: 123),
      connectionGeneration: 1,
    ),
  );

  ResponseBody respond(RequestOptions options) {
    if (options.method == 'POST') {
      final data = options.data as Map<String, dynamic>;
      if (data['expectedRevision'] != revision) {
        return _json({
          'code': 'guardRevisionMismatch',
          'message': 'Revision changed',
        }, status: 409);
      }
      armed = !options.path.endsWith('/disarm');
      ready = armed && options.path.endsWith('/refresh');
      session = armed ? data['sessionId'] as String : null;
      revision++;
    }
    return _json({
      'armed': armed,
      'interfaceReady': ready,
      'revision': revision,
      'sessionId': session,
    });
  }

  Future<void> close() async {
    await service.close();
    await crashes.close();
  }
}

ResponseBody _json(Map<String, Object?> data, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

final class _GuardAdapter implements HttpClientAdapter {
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  _GuardAdapter(this.respond);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);

  @override
  void close({bool force = false}) {}
}
