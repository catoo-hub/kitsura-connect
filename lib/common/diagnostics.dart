import 'dart:io';

import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';

final _diagnosticSecrets = RegExp(
  r'''\b(?:password|passwd|secret|token|authorization|cookie|uuid|(?:x-)?hwid|private[-_ ]?key|public[-_ ]?key|psk|authentication|ageSecretKey|username|user|sni|servername|server|host|profile)["']?\s*[:=]\s*[^\r\n]*''',
  caseSensitive: false,
);
final _diagnosticUrls = RegExp(
  r'''[a-z][a-z0-9+.-]*(?:://|%3a%2f%2f)[^\s<>"']+''',
  caseSensitive: false,
);
final _diagnosticMultilineSecret = RegExp(
  r'''\b(?:password|passwd|secret|token|authorization|cookie|(?:x-)?hwid|private[-_ ]?key|psk|authentication)["']?\s*[:=]\s*(?:[|>]|["'][^"'\r\n]*[\r\n])''',
  caseSensitive: false,
);
final _diagnosticPaths = RegExp(
  r'''(?:[a-z]:[\\/]|\\\\)[^\r\n"'<>]*|(?<!\w)/(?:[^\s/"'<>]+/)+[^\s"'<>]*''',
  caseSensitive: false,
);
final _diagnosticHosts = RegExp(
  r'\b[a-z0-9_+-]+(?:\.[a-z0-9_-]+)+\b',
  caseSensitive: false,
);
final _diagnosticAddresses = RegExp(
  r'(?<![\w:])[a-f0-9:.]*:[a-f0-9:.]+(?:%[\w.-]+)?(?![\w:])',
  caseSensitive: false,
);

String redactDiagnostics(String text, {Iterable<String> secrets = const []}) {
  if (text.length > 32768) {
    return '[oversized log entry omitted]';
  }
  if (_diagnosticMultilineSecret.hasMatch(text)) {
    return '[multiline credential entry omitted]';
  }
  var result = text.replaceAll(
    RegExp(r'-----BEGIN [\s\S]*?(?:-----END [^\r\n]*|$)'),
    '[key omitted]',
  );
  final orderedSecrets =
      secrets.where((value) => value.isNotEmpty).toSet().toList()
        ..sort((first, second) => second.length.compareTo(first.length));
  for (final secret in orderedSecrets) {
    result = result.replaceAll(secret, '[redacted]');
    result = result.replaceAll(Uri.encodeComponent(secret), '[redacted]');
  }
  result = result
      .replaceAll(_diagnosticUrls, '[url]')
      .replaceAll(_diagnosticSecrets, '[credential or endpoint omitted]')
      .replaceAll(
        RegExp(r'\b(?:Bearer|Basic)\s+\S+', caseSensitive: false),
        '[authorization]',
      )
      .replaceAll(_diagnosticPaths, '[path]')
      .replaceAll(RegExp(r'\S+@\S+'), '[account]')
      .replaceAll(
        RegExp(
          r'\b[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}\b',
          caseSensitive: false,
        ),
        '[id]',
      )
      .replaceAll(RegExp(r'[A-Za-z0-9_+/=-]{32,}'), '[token]')
      .replaceAllMapped(_diagnosticAddresses, (match) {
        final value = match[0]!;
        return InternetAddress.tryParse(value.split('%').first) == null
            ? value
            : '[address]';
      })
      .replaceAll(RegExp(r'\b[a-zA-Z][\w.-]*:\d+\b'), '[endpoint]')
      .replaceAll(_diagnosticHosts, '[host]');
  return result.length > 4096
      ? '${result.substring(0, 4096)}\n[truncated]'
      : result;
}

String buildDiagnostics({
  required String error,
  required Iterable<String> logs,
  Iterable<String> secrets = const [],
  String? version,
}) {
  final recent = logs.toList();
  final start = (recent.length - 100).clamp(0, recent.length);
  return [
    'Kitsura Connect diagnostics',
    if (version != null) 'Version: $version',
    'Platform: ${Platform.operatingSystem}',
    'Time: ${DateTime.now().toUtc().toIso8601String()}',
    'Error: ${redactDiagnostics(error, secrets: secrets)}',
    'Recent logs (credentials, endpoints and paths removed):',
    for (final log in recent.skip(start))
      redactDiagnostics(log, secrets: secrets),
  ].join('\n');
}

String collectDiagnostics(String error) {
  if (!globalState.isAttach) {
    return buildDiagnostics(error: error, logs: const []);
  }
  final container = globalState.container;
  final auth = container.read(networkSettingProvider).authentication;
  final dav = container.read(davSettingProvider);
  final profiles = container.read(profilesProvider);
  final secrets = [
    auth.username,
    auth.password,
    container.read(patchClashConfigProvider).secret,
    ...container.read(excludeSSIDsProvider),
    for (final provider in container.read(providersProvider)) ...[
      provider.name,
      if (provider.path != null) provider.path!,
    ],
    for (final group in container.read(groupsProvider)) ...[
      group.name,
      for (final proxy in group.all) proxy.name,
    ],
    if (dav != null) ...[dav.user, dav.password, dav.uri],
    for (final profile in profiles) ...[
      profile.label,
      profile.url,
      profile.ageSecretKey,
    ],
  ];
  return buildDiagnostics(
    error: error,
    logs: container
        .read(logsProvider)
        .list
        .map((log) => '${log.dateTime} [${log.logLevel.name}] ${log.payload}'),
    secrets: secrets,
    version:
        '${globalState.packageInfo.version}+${globalState.packageInfo.buildNumber}',
  );
}
