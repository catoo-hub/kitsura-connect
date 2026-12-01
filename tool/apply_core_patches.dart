import 'dart:io';

void main() {
  applyCorePatches(Directory.fromUri(Platform.script.resolve('../')));
  stdout.writeln('Kitsura core patches applied.');
}

void applyCorePatches(Directory root) {
  for (final name in [
    'mihomo-alpha.patch',
    'tls-fragment-hook.patch',
    'protected-connection.patch',
  ]) {
    _applyCorePatch(root, name);
  }
}

void _applyCorePatch(Directory root, String name) {
  final core = Directory('${root.path}/core/Clash.Meta');
  final patch = File('${root.path}/core/patches/$name');
  ProcessResult apply(List<String> flags) => Process.runSync('git', [
    '-C',
    core.path,
    'apply',
    ...flags,
    patch.absolute.path,
  ]);

  final check = apply(['--check']);
  if (check.exitCode != 0) {
    if (apply(['--reverse', '--check']).exitCode == 0) {
      return;
    }
    throw ProcessException(
      'git',
      ['apply', '--check', patch.path],
      'Core patch does not match the checkout: ${check.stderr}',
      check.exitCode,
    );
  }
  final result = apply([]);
  if (result.exitCode != 0) {
    throw ProcessException(
      'git',
      ['apply', patch.path],
      result.stderr.toString(),
      result.exitCode,
    );
  }
}
