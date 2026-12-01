import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/apply_core_patches.dart';

void main() {
  test('core patch applies once and rejects a conflicting checkout', () {
    final root = Directory.systemTemp.createTempSync('kitsura_core_patch_');
    addTearDown(() => root.deleteSync(recursive: true));
    final core = Directory('${root.path}/core/Clash.Meta')
      ..createSync(recursive: true);
    final init = Process.runSync('git', ['init', core.path]);
    expect(init.exitCode, 0, reason: init.stderr.toString());
    final target = File('${core.path}/sample.txt')
      ..writeAsStringSync('before\n');
    final patch = File('${root.path}/core/patches/tls-fragment-hook.patch');
    patch.parent.createSync(recursive: true);
    patch.writeAsStringSync('''
diff --git a/sample.txt b/sample.txt
--- a/sample.txt
+++ b/sample.txt
@@ -1 +1 @@
-before
+after
''');
    File('${core.path}/alpha.txt').writeAsStringSync('before\n');
    File('${root.path}/core/patches/mihomo-alpha.patch').writeAsStringSync(
      patch.readAsStringSync().replaceAll('sample.txt', 'alpha.txt'),
    );
    File('${core.path}/protection.txt').writeAsStringSync('before\n');
    File(
      '${root.path}/core/patches/protected-connection.patch',
    ).writeAsStringSync(
      patch.readAsStringSync().replaceAll('sample.txt', 'protection.txt'),
    );

    applyCorePatches(root);
    expect(target.readAsLinesSync(), ['after']);
    expect(File('${core.path}/alpha.txt').readAsLinesSync(), ['after']);
    applyCorePatches(root);
    expect(target.readAsLinesSync(), ['after']);
    target.writeAsStringSync('conflict\n');
    expect(() => applyCorePatches(root), throwsA(isA<ProcessException>()));
    expect(target.readAsStringSync(), 'conflict\n');
  });
}
