import 'package:dio/dio.dart';
import 'package:fl_clash/common/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('removes subscription links, share links and credentials', () {
    final report = redactDiagnostics('''
GET https://panel.example/sub/secret-path?token=query-secret failed: HTTP 403
vless://f23d83ad-1313-494c-af14-c54608f96de8@server.example:443#Personal
Authorization: Bearer auth-secret
{"password": "password-secret", "token": "token-secret"}
cookie=session-secret
private-key: private-secret
Basic base64-secret
-----BEGIN PRIVATE KEY-----
private material
-----END PRIVATE KEY-----
''');
    for (final secret in [
      'panel.example',
      'secret-path',
      'query-secret',
      'f23d83ad',
      'Personal',
      'auth-secret',
      'password-secret',
      'token-secret',
      'session-secret',
      'private-secret',
      'base64-secret',
      'private material',
    ]) {
      expect(report, isNot(contains(secret)), reason: secret);
    }
    expect(report, contains('HTTP 403'));
  });

  test('removes addresses, accounts, profile names and local paths', () {
    final report = redactDiagnostics(
      'dial 192.0.2.10:443 -> [2001:db8::1]:443 connection refused\n'
      'lookup home.example failed\n'
      'dial private-router:443 connection refused\n'
      'user@example.test\n'
      r'C:\Users\someone\private profile\config.yaml'
      '\n/home/someone/profile/config.yaml\n'
      r'\\private-pc\profiles\config.yaml'
      '\nMy personal profile\nshort-password\n',
      secrets: ['My personal profile', 'short-password'],
    );
    for (final secret in [
      '192.0.2.10',
      '2001:db8::1',
      'home.example',
      'private-router',
      'user@',
      'someone',
      'private-pc',
      'My personal profile',
      'short-password',
    ]) {
      expect(report, isNot(contains(secret)), reason: secret);
    }
    expect(report, contains('connection refused'));
    expect(report, contains('lookup'));
  });

  test('hides encoded known secrets and standalone tokens', () {
    final report = redactDiagnostics(
      'bad secret%20with%20spaces\n'
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.secret.signature\n'
      'f23d83ad-1313-494c-af14-c54608f96de8\n',
      secrets: ['secret with spaces'],
    );
    expect(report, isNot(contains('secret%20with')));
    expect(report, isNot(contains('eyJhbGci')));
    expect(report, isNot(contains('f23d83ad')));
  });

  test('removes HWID values from Dio request header maps', () {
    for (final header in ['x-hwid', 'X-HWID', 'HWID', 'hwid']) {
      final options = RequestOptions(
        path: '/subscription',
        headers: {header: 'short-device-id'},
      );
      final report = buildDiagnostics(
        error: 'HTTP 403: HWID was not accepted',
        logs: ['Dio request headers: ${options.headers}'],
      );
      expect(report, isNot(contains('short-device-id')), reason: header);
      expect(report, contains('HTTP 403: HWID was not accepted'));
    }
  });

  test('removes bare SHA256 device IDs from diagnostic errors and logs', () {
    const hwid =
        '0123456789abcdef0123456789abcdef'
        '0123456789abcdef0123456789abcdef';
    final report = buildDiagnostics(
      error: 'Device $hwid was rejected',
      logs: ['Device ${hwid.toUpperCase()}'],
    );
    expect(report.toLowerCase(), isNot(contains(hwid)));
    expect(report, contains('was rejected'));
  });

  test('removes encoded URLs and overlapping known secrets in full', () {
    final report = redactDiagnostics(
      'https%3A%2F%2Fpanel.example%2Fsub%2Fshortsecret\nshort-password',
      secrets: ['short', 'short-password'],
    );
    expect(report, isNot(contains('shortsecret')));
    expect(report, isNot(contains('-password')));
  });

  test(
    'omits multiline credentials instead of exposing continuation lines',
    () {
      for (final credential in [
        'password: |\n  short-secret\n',
        'secret: >\n  short-secret\n',
        'password: "first line\nshort-secret"',
      ]) {
        expect(
          redactDiagnostics(credential),
          '[multiline credential entry omitted]',
        );
      }
    },
  );

  test('keeps actionable errors and bounds report size', () {
    final report = buildDiagnostics(
      error: 'VPN establishment was rejected by the system',
      logs: [
        'old entry',
        for (var index = 0; index < 100; index++) 'recent entry $index',
      ],
      version: '1.0.0+1',
    );
    expect(report, contains('VPN establishment was rejected by the system'));
    expect(report, contains('Version: 1.0.0+1'));
    expect(report, isNot(contains('old entry')));
    expect(report, contains('recent entry 99'));
    expect(redactDiagnostics('x' * 32769), '[oversized log entry omitted]');
  });
}
