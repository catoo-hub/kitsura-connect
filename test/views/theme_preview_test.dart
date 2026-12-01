import 'dart:ui' as ui;

import 'package:fl_clash/features/connect/world_map.dart';
import 'package:fl_clash/views/theme_preview.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final floatingBar in [false, true]) {
      testWidgets('Connect preview paints its map and button above the '
          '$brightness floating=$floatingBar navigation', (tester) async {
        await tester.runAsync(ConnectMapData.load);
        final scheme = ColorScheme.fromSeed(
          seedColor: const Color(0xFF0868F9),
          brightness: brightness,
        );
        final key = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 200,
                  height: 360,
                  child: MiniScreen(
                    colorScheme: scheme,
                    floatingBar: floatingBar,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final pixels = data.buffer.asUint8List();
          int count(Color color, Rect area) {
            var matches = 0;
            final argb = color.toARGB32();
            for (var y = area.top.toInt(); y < area.bottom; y++) {
              for (var x = area.left.toInt(); x < area.right; x++) {
                final i = (y * image.width + x) * 4;
                if (pixels[i] == (argb >> 16 & 255) &&
                    pixels[i + 1] == (argb >> 8 & 255) &&
                    pixels[i + 2] == (argb & 255)) {
                  matches++;
                }
              }
            }
            return matches;
          }

          final dark = brightness == Brightness.dark;
          const mapArea = Rect.fromLTRB(15, 50, 185, 200);
          expect(
            count(Color(dark ? 0xFF262A30 : 0xFFD4D5D6), mapArea),
            greaterThan(500),
          );
          expect(
            count(Color(dark ? 0xFF343A43 : 0xFFE6E7E8), mapArea),
            greaterThan(500),
          );
          expect(
            count(
              const Color(0xFF0868F9),
              const Rect.fromLTRB(120, 180, 185, 320),
            ),
            greaterThan(200),
          );
          image.dispose();
        });
        expect(tester.takeException(), isNull);
      });
    }
  }
}
