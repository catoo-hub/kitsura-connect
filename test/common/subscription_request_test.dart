import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/app_paths.dart';

class _SubscriptionAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int status = 200;
  Map<String, List<String>> headers = {};
  ResponseBody Function(RequestOptions)? answer;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (answer != null) return answer!(options);
    return ResponseBody.fromBytes(
      utf8.encode('proxies: []'),
      status,
      headers: headers,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const hwid =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const deviceHeaders = {
    'x-hwid': hwid,
    'x-device-os': 'Windows',
    'x-ver-os': '10.0.26100',
  };
  late Request client;
  late _SubscriptionAdapter adapter;
  late ProviderContainer container;

  setUp(() {
    loadAppLocalizations(const Locale('en'));
    container = ProviderContainer();
    globalState.container = container;
    globalState.packageInfo = PackageInfo(
      appName: 'Kitsura Connect',
      packageName: 'io.kitsura.connect',
      version: '0.1.1',
      buildNumber: '1',
    );
    adapter = _SubscriptionAdapter();
    client = Request()
      ..downloadDio.httpClientAdapter = adapter
      ..readSubscriptionDeviceHeaders = () async => deviceHeaders;
  });

  tearDown(() {
    client.downloadDio.close(force: true);
    container.dispose();
  });

  test('non-HTTPS subscriptions fail before reading or sending HWID', () async {
    var identityReads = 0;
    client.readSubscriptionDeviceHeaders = () async {
      identityReads++;
      return deviceHeaders;
    };
    for (final url in [
      'http://example.test/sub',
      'http://name:pass@127.0.0.1/sub',
      'ftp://example.test/sub',
      'https:/sub',
    ]) {
      await expectLater(
        client.getSubscriptionResponseForUrl(url),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.subscriptionRequiresHttps,
          ),
        ),
      );
    }
    expect(identityReads, 0);
    expect(adapter.requests, isEmpty);
  });

  test(
    'subscription carries device headers, user agent and URL credentials',
    () async {
      await client.getSubscriptionResponseForUrl(
        'https://name:p%40ss@example.test/sub',
      );
      final options = adapter.requests.single;
      expect(options.uri.userInfo, isEmpty);
      expect(options.headers['x-hwid'], hwid);
      expect(options.headers['x-device-os'], 'Windows');
      expect(options.headers['x-ver-os'], '10.0.26100');
      expect(
        options.headers['User-Agent'],
        startsWith('clash-verge/v0.1.1 kitsura-connect/v0.1.1 '),
      );
      expect(
        options.headers['authorization'],
        'Basic ${base64.encode(utf8.encode('name:p@ss'))}',
      );
    },
  );

  test(
    'configured user agent remains available to subscription servers',
    () async {
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(globalUa: 'custom-client'));
      await client.getSubscriptionResponseForUrl('https://example.test/sub');
      expect(adapter.requests.single.headers['User-Agent'], 'custom-client');
    },
  );

  test('HWID never persists into other file or text downloads', () async {
    await client.getSubscriptionResponseForUrl('https://example.test/sub');
    await client.getFileResponseForUrl('https://example.test/asset');
    await client.getTextResponseForUrl('https://example.test/script');
    for (final options in adapter.requests.skip(1)) {
      expect(
        options.headers.keys.any(
          (key) => key.toLowerCase().startsWith('x-hwid'),
        ),
        isFalse,
      );
      expect(options.headers.containsKey('x-device-os'), isFalse);
    }
  });

  for (final status in [200, 403, 404]) {
    for (final header in ['x-hwid-max-devices-reached', 'x-hwid-limit']) {
      test('$header at HTTP $status reports the device limit', () async {
        adapter
          ..status = status
          ..headers = {
            header: ['TRUE'],
          };
        await expectLater(
          client.getSubscriptionResponseForUrl('https://example.test/sub'),
          throwsA(
            isA<MessageException>().having(
              (error) => error.message,
              'message',
              currentAppLocalizations.hwidDeviceLimitReached,
            ),
          ),
        );
      });
    }
  }

  test(
    'rejected HWID produces its own error and false flags do not block',
    () async {
      adapter.headers = {
        'x-hwid-not-supported': ['true'],
      };
      await expectLater(
        client.getSubscriptionResponseForUrl('https://example.test/sub'),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.hwidNotAccepted,
          ),
        ),
      );
      adapter.headers = {
        'x-hwid-not-supported': ['false'],
        'x-hwid-max-devices-reached': ['false'],
      };
      expect(
        (await client.getSubscriptionResponseForUrl(
          'https://example.test/sub',
        )).statusCode,
        200,
      );
    },
  );

  test('unrelated HTTP failures keep their original cause', () async {
    adapter.status = 503;
    await expectLater(
      client.getSubscriptionResponseForUrl('https://example.test/sub'),
      throwsA(
        isA<DioException>().having(
          (error) => error.response?.statusCode,
          'status',
          503,
        ),
      ),
    );
  });

  for (final destination in ['/final', 'https://example.test/final']) {
    test(
      'same-origin redirect $destination keeps HWID and credentials',
      () async {
        adapter.answer = (_) => adapter.requests.length == 1
            ? ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': [destination],
                },
              )
            : ResponseBody.fromString('proxies: []', 200);
        await client.getSubscriptionResponseForUrl(
          'https://name:pass@example.test/sub',
        );
        expect(adapter.requests, hasLength(2));
        expect(adapter.requests.last.uri.path, '/final');
        for (final options in adapter.requests) {
          expect(options.followRedirects, isFalse);
          expect(options.headers['x-hwid'], hwid);
          expect(options.headers.containsKey('authorization'), isTrue);
        }
      },
    );
  }

  for (final destination in [
    'https://cdn.test/sub',
    'https://example.test:444/sub',
  ]) {
    test(
      'redirect to $destination does not expose identity or credentials',
      () async {
        adapter.answer = (_) => adapter.requests.length == 1
            ? ResponseBody.fromString(
                '',
                307,
                headers: {
                  'location': [destination],
                },
              )
            : ResponseBody.fromString('proxies: []', 200);
        await client.getSubscriptionResponseForUrl(
          'https://name:pass@example.test/sub',
        );
        expect(adapter.requests, hasLength(2));
        final headers = adapter.requests.last.headers;
        for (final key in [
          'x-hwid',
          'x-device-os',
          'x-ver-os',
          'authorization',
        ]) {
          expect(headers.containsKey(key), isFalse);
        }
        expect(headers.containsKey('User-Agent'), isTrue);
      },
    );
  }

  for (final destination in [
    'http://example.test/sub',
    'file:///tmp/sub',
    '',
  ]) {
    test(
      'unsafe redirect $destination is rejected before following it',
      () async {
        adapter
          ..status = 302
          ..headers = {
            'location': [destination],
          };
        await expectLater(
          client.getSubscriptionResponseForUrl('https://example.test/sub'),
          throwsA(
            isA<MessageException>().having(
              (error) => error.message,
              'message',
              currentAppLocalizations.subscriptionRedirectError,
            ),
          ),
        );
        expect(adapter.requests, hasLength(1));
      },
    );
  }

  test('redirect loops are bounded', () async {
    adapter
      ..status = 308
      ..headers = {
        'location': ['/again'],
      };
    await expectLater(
      client.getSubscriptionResponseForUrl('https://example.test/sub'),
      throwsA(isA<MessageException>()),
    );
    expect(adapter.requests, hasLength(6));
  });

  test(
    'invalid or unavailable identity fails before making an HTTP request',
    () async {
      for (final value in ['', 'short', 'contains_spaces_here', 'a' * 65]) {
        client.readSubscriptionDeviceHeaders = () async => {'x-hwid': value};
        await expectLater(
          client.getSubscriptionResponseForUrl('https://example.test/sub'),
          throwsA(
            isA<MessageException>().having(
              (error) => error.message,
              'message',
              currentAppLocalizations.hwidUnavailable,
            ),
          ),
        );
      }
      client.readSubscriptionDeviceHeaders = () async =>
          throw StateError('device read failed');
      await expectLater(
        client.getSubscriptionResponseForUrl('https://example.test/sub'),
        throwsA(isA<MessageException>()),
      );
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'profile import and refresh send HWID; rejected refresh keeps the file',
    () async {
      final home = await Directory.systemTemp.createTemp(
        'kitsura-hwid-profile-',
      );
      await useAppPaths(home);
      final previousAdapter = request.downloadDio.httpClientAdapter;
      final previousIdentity = request.readSubscriptionDeviceHeaders;
      request.downloadDio.httpClientAdapter = adapter;
      request.readSubscriptionDeviceHeaders = () async => deviceHeaders;
      addTearDown(() async {
        request.downloadDio.httpClientAdapter = previousAdapter;
        request.readSubscriptionDeviceHeaders = previousIdentity;
        await home.delete(recursive: true);
      });
      var profile = Profile.normal(url: 'https://example.test/sub');
      profile = await profile.update(validate: (_, _) async => null);
      profile = await profile.update(validate: (_, _) async => null);
      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests.every((options) => options.headers['x-hwid'] == hwid),
        isTrue,
      );
      adapter
        ..status = 404
        ..headers = {
          'x-hwid-max-devices-reached': ['true'],
        };
      await expectLater(
        profile.update(validate: (_, _) async => null),
        throwsA(isA<MessageException>()),
      );
      expect(await (await profile.file).readAsString(), 'proxies: []');
    },
  );
}
