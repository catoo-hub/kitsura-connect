import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app.dart';

final _deviceIdentity = DeviceIdentity(
  platform: Platform.operatingSystem,
  osVersion: Platform.operatingSystemVersion,
  readAndroidId: () => App().getDeviceId(),
);

Future<Map<String, String>> subscriptionDeviceHeaders() =>
    _deviceIdentity.headers();

class DeviceIdentity {
  DeviceIdentity({
    required this.platform,
    required this.osVersion,
    required this.readAndroidId,
    this.startProcess = Process.start,
    this.readFile = _readFile,
    this.timeout = const Duration(seconds: 3),
  });

  final String platform;
  final String osVersion;
  final Future<String?> Function() readAndroidId;
  final Future<Process> Function(String, List<String>) startProcess;
  final Future<String> Function(String) readFile;
  final Duration timeout;
  Future<Map<String, String>>? _pending;
  Map<String, String>? _headers;

  static Future<String> _readFile(String path) => File(path).readAsString();

  Future<Map<String, String>> headers() {
    final cached = _headers;
    if (cached != null) return Future.value(cached);
    return _pending ??= _loadHeaders()
        .then((headers) {
          _headers = headers;
          return headers;
        })
        .whenComplete(() => _pending = null);
  }

  Future<Map<String, String>> _loadHeaders() async {
    try {
      final id = await _readId();
      if (id == null) throw StateError('Device identity unavailable');
      final os = switch (platform) {
        'windows' => 'Windows',
        'android' => 'Android',
        'macos' => 'macOS',
        'linux' => 'Linux',
        _ => throw StateError('Device identity unavailable'),
      };
      final version = osVersion
          .replaceAll(RegExp(r'[^\x20-\x7e]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return Map.unmodifiable({
        'x-hwid': sha256
            .convert(utf8.encode('kitsura-connect:hwid:v1:$platform:$id'))
            .toString(),
        'x-device-os': os,
        if (version.isNotEmpty)
          'x-ver-os': version.substring(0, version.length.clamp(0, 128)),
      });
    } catch (_) {
      throw StateError('Device identity unavailable');
    }
  }

  Future<String?> _readId() async {
    switch (platform) {
      case 'windows':
        final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
        final output = await _command('$root\\System32\\reg.exe', [
          'query',
          r'HKLM\SOFTWARE\Microsoft\Cryptography',
          '/v',
          'MachineGuid',
          '/reg:64',
        ]);
        final raw = RegExp(
          r'^\s*MachineGuid\s+REG_SZ\s+(\S+)\s*$',
          multiLine: true,
          caseSensitive: false,
        ).firstMatch(output)?[1];
        return _guid(raw);
      case 'macos':
        final output = await _command('/usr/sbin/ioreg', [
          '-rd1',
          '-c',
          'IOPlatformExpertDevice',
        ]);
        final raw = RegExp(
          r'"IOPlatformUUID"\s*=\s*"([^"]+)"',
        ).firstMatch(output)?[1];
        return _guid(raw);
      case 'linux':
        for (final path in ['/etc/machine-id', '/var/lib/dbus/machine-id']) {
          try {
            final id = _hex(await readFile(path).timeout(timeout), 32);
            if (id != null) return id;
          } catch (_) {
            continue;
          }
        }
        return null;
      case 'android':
        final raw = await readAndroidId().timeout(timeout);
        final value = raw?.trim().toLowerCase();
        if (value == null || !RegExp(r'^[0-9a-f]{1,16}$').hasMatch(value)) {
          return null;
        }
        return _hex(value.padLeft(16, '0'), 16);
      default:
        return null;
    }
  }

  static String? _guid(String? raw) {
    final value = raw?.trim().toLowerCase();
    if (value == null ||
        !RegExp(
          r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$',
        ).hasMatch(value)) {
      return null;
    }
    return _hex(value.replaceAll('-', ''), 32);
  }

  static String? _hex(String? raw, int length) {
    final value = raw?.trim().toLowerCase();
    if (value == null ||
        value.length != length ||
        !RegExp(r'^[0-9a-f]+$').hasMatch(value) ||
        RegExp(r'^0+$').hasMatch(value)) {
      return null;
    }
    return value;
  }

  Future<String> _command(String executable, List<String> arguments) async {
    Process? process;
    var timedOut = false;
    final read = () async {
      final started = await startProcess(executable, arguments);
      process = started;
      if (timedOut) {
        started.kill(ProcessSignal.sigkill);
        throw StateError('Device identity unavailable');
      }
      final (exitCode, output, _) = await (
        started.exitCode,
        started.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .join(),
        started.stderr.drain<void>(),
      ).wait;
      if (exitCode != 0) throw StateError('Device identity unavailable');
      return output;
    }();
    try {
      return await read.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      process?.kill(ProcessSignal.sigkill);
      rethrow;
    }
  }
}
