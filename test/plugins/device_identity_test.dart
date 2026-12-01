import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/device_identity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _guid = '01234567-89AB-CDEF-0123-456789ABCDEF';
const _hex = '0123456789abcdef0123456789abcdef';

DeviceIdentity _identity(
  String platform, {
  String osVersion = '1.2.3',
  Future<String?> Function()? android,
  Future<Process> Function(String, List<String>)? process,
  Future<String> Function(String)? file,
  Duration timeout = const Duration(seconds: 1),
}) => DeviceIdentity(
  platform: platform,
  osVersion: osVersion,
  readAndroidId: android ?? () => throw StateError('Unexpected Android read'),
  startProcess:
      process ?? (_, _) => throw StateError('Unexpected process start'),
  readFile: file ?? (_) => throw StateError('Unexpected file read'),
  timeout: timeout,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Windows reads only MachineGuid from the 64-bit registry view',
    () async {
      final process = _FakeProcess('  MachineGuid    REG_SZ    $_guid\r\n');
      final identity = _identity(
        'windows',
        process: (executable, args) async {
          expect(executable, endsWith(r'\System32\reg.exe'));
          expect(executable, matches(RegExp(r'^[A-Za-z]:[\\/]')));
          expect(args, [
            'query',
            r'HKLM\SOFTWARE\Microsoft\Cryptography',
            '/v',
            'MachineGuid',
            '/reg:64',
          ]);
          return process;
        },
      );

      final headers = await identity.headers();
      expect(
        headers['x-hwid'],
        '18ad9654bb89d49893d095be407b6aac6855c4ed335b3776990b9975243edac6',
      );
      expect(headers['x-hwid'], isNot(contains(_hex)));
      expect(headers['x-device-os'], 'Windows');
      expect(headers['x-ver-os'], '1.2.3');
      expect(process.killed, isFalse);
    },
  );

  test('macOS selects the platform UUID and scopes its hash by OS', () async {
    final mac = _identity(
      'macos',
      process: (executable, args) async {
        expect(executable, '/usr/sbin/ioreg');
        expect(args, ['-rd1', '-c', 'IOPlatformExpertDevice']);
        return _FakeProcess('"IOPlatformUUID" = "$_guid"');
      },
    );
    final linux = _identity('linux', file: (_) async => _hex);
    expect((await mac.headers())['x-device-os'], 'macOS');
    expect(
      (await mac.headers())['x-hwid'],
      isNot((await linux.headers())['x-hwid']),
    );
  });

  test(
    'Linux falls back from an invalid machine-id and normalizes it',
    () async {
      final paths = <String>[];
      final identity = _identity(
        'linux',
        file: (path) async {
          paths.add(path);
          return path == '/etc/machine-id' ? 'uninitialized\n' : ' $_hex\n';
        },
      );
      final other = _identity('linux', file: (_) async => _hex.toUpperCase());
      expect(await identity.headers(), await other.headers());
      expect(paths, ['/etc/machine-id', '/var/lib/dbus/machine-id']);
    },
  );

  test('Android reads ANDROID_ID through the existing app channel', () async {
    const channel = MethodChannel('$packageName/app');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getDeviceId');
      return '0123456789ABCDEF';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final identity = _identity('android', android: () => App().getDeviceId());
    final padded = _identity('android', android: () async => '123456789abcdef');
    expect(await identity.headers(), await padded.headers());
    expect((await identity.headers())['x-device-os'], 'Android');
  });

  test('concurrent reads share a successful immutable cached result', () async {
    final read = Completer<String>();
    var count = 0;
    final identity = _identity(
      'linux',
      file: (_) {
        count++;
        return read.future;
      },
    );
    final first = identity.headers();
    final second = identity.headers();
    read.complete(_hex);
    final headers = await first;
    expect(await second, same(headers));
    expect(await identity.headers(), same(headers));
    expect(count, 1);
    expect(() => headers['x-hwid'] = 'changed', throwsUnsupportedError);
  });

  test(
    'failed reads retry without returning or exposing the source error',
    () async {
      var attempts = 0;
      final identity = _identity(
        'android',
        android: () async {
          if (++attempts == 1) throw StateError('secret $_guid');
          return '0123456789abcdef';
        },
      );
      await expectLater(
        identity.headers(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Device identity unavailable',
          ),
        ),
      );
      expect((await identity.headers())['x-hwid'], hasLength(64));
      expect(attempts, 2);
    },
  );

  for (final invalid in ['', '0', '0000000000000000', 'not-an-id', '1' * 17]) {
    test('rejects invalid Android ID ${jsonEncode(invalid)}', () async {
      final identity = _identity('android', android: () async => invalid);
      await expectLater(identity.headers(), throwsStateError);
    });
  }

  test(
    'rejects zero GUIDs, zero machine IDs and unsupported platforms',
    () async {
      await expectLater(
        _identity(
          'windows',
          process: (_, _) async => _FakeProcess(
            'MachineGuid REG_SZ 00000000-0000-0000-0000-000000000000',
          ),
        ).headers(),
        throwsStateError,
      );
      await expectLater(
        _identity('linux', file: (_) async => '0' * 32).headers(),
        throwsStateError,
      );
      await expectLater(_identity('unknown').headers(), throwsStateError);
    },
  );

  test('nonzero command exit cannot supply a valid identity', () async {
    await expectLater(
      _identity(
        'macos',
        process: (_, _) async =>
            _FakeProcess('"IOPlatformUUID" = "$_guid"', code: 1),
      ).headers(),
      throwsStateError,
    );
  });

  test('timeout kills only the process it started', () async {
    final process = _FakeProcess('', pending: true);
    final identity = _identity(
      'windows',
      timeout: const Duration(milliseconds: 1),
      process: (_, _) async => process,
    );
    await expectLater(identity.headers(), throwsStateError);
    expect(process.killed, isTrue);
  });

  test('a process that starts after timeout is also terminated', () async {
    final started = Completer<Process>();
    final identity = _identity(
      'windows',
      timeout: const Duration(milliseconds: 1),
      process: (_, _) => started.future,
    );
    await expectLater(identity.headers(), throwsStateError);
    final process = _FakeProcess('');
    started.complete(process);
    await Future<void>.delayed(Duration.zero);
    expect(process.killed, isTrue);
  });

  test('OS metadata is bounded ASCII without header injection', () async {
    final identity = _identity(
      'linux',
      osVersion: '1.2\r\nInjected: тест\u0000${'x' * 150}',
      file: (_) async => _hex,
    );
    final headers = await identity.headers();
    expect(headers['x-ver-os'], hasLength(128));
    expect(headers['x-ver-os'], matches(RegExp(r'^[\x20-\x7e]+$')));
  });
}

class _FakeProcess implements Process {
  _FakeProcess(String output, {int code = 0, bool pending = false})
    : stdout = Stream.value(utf8.encode(output)) {
    if (!pending) _exit.complete(code);
  }

  final _exit = Completer<int>();
  bool killed = false;

  @override
  final Stream<List<int>> stdout;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    expect(signal, ProcessSignal.sigkill);
    killed = true;
    if (!_exit.isCompleted) _exit.complete(-1);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
