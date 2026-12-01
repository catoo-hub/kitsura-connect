import 'package:fl_clash/features/connect/connect.dart';
import 'package:fl_clash/features/connect/world_map.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

Widget _app({
  bool running = false,
  bool busy = false,
  bool suspended = false,
  bool hasProfile = true,
  double width = 390,
  double textScale = 1,
  VoidCallback? onToggle,
  VoidCallback? onSelect,
}) => TestApp(
  locale: const Locale('en'),
  child: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: Center(
      child: SizedBox(
        width: width,
        height: 600 * textScale,
        child: ConnectPanel(
          running: running,
          ready: true,
          busy: busy,
          suspended: suspended,
          hasProfile: hasProfile,
          location: 'Optimal location',
          server: 'Germany / Frankfurt',
          countryCode: 'DE',
          ip: '203.0.113.42',
          traffic: const Traffic(down: 1250000, up: 250000),
          delay: 32,
          duration: 93000,
          onToggle: onToggle ?? () {},
          onSelect: onSelect ?? () {},
          importButton: const Text('Import subscription'),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'stopped view hides stale exit and traffic and allows connecting',
    (tester) async {
      var connects = 0;
      var selections = 0;
      await tester.pumpWidget(
        _app(onToggle: () => connects++, onSelect: () => selections++),
      );
      expect(find.text('OFF'), findsOneWidget);
      expect(find.text('203.0.113.42'), findsNothing);
      expect(find.text('Download'), findsNothing);
      expect(
        tester
            .widget<ConnectWorldMap>(find.byType(ConnectWorldMap))
            .countryCode,
        isNull,
      );
      await tester.tap(find.text('Connect'));
      await tester.tap(find.text('Optimal location'));
      expect(connects, 1);
      expect(selections, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'connected view renders measured rates, selected exit and duration',
    (tester) async {
      await tester.pumpWidget(_app(running: true));
      expect(find.text('ON'), findsOneWidget);
      expect(find.text('203.0.113.42'), findsOneWidget);
      expect(
        find.text('Germany / Frankfurt', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('10.0 Mbps', findRichText: true), findsOneWidget);
      expect(find.text('2.0 Mbps', findRichText: true), findsOneWidget);
      expect(find.text('32 ms', findRichText: true), findsOneWidget);
      expect(find.text('00:01:33'), findsOneWidget);
      expect(
        tester
            .widget<ConnectWorldMap>(find.byType(ConnectWorldMap))
            .countryCode,
        'DE',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a pending transition cannot double-submit or claim connected', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _app(running: true, busy: true, onToggle: () => taps++),
    );
    expect(find.text('ON'), findsNothing);
    expect(find.text('203.0.113.42'), findsNothing);
    await tester.tap(find.text('Loading…').last);
    expect(taps, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first launch asks for a subscription and disables connect', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_app(hasProfile: false, onToggle: () => taps++));
    expect(find.text('Import subscription'), findsOneWidget);
    expect(find.text('Optimal location'), findsNothing);
    await tester.tap(find.text('Connect'));
    expect(taps, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('suspended session offers disconnect without claiming an exit', (
    tester,
  ) async {
    await tester.pumpWidget(_app(running: true, suspended: true));
    expect(find.text('ON'), findsNothing);
    expect(find.text('203.0.113.42'), findsNothing);
    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact screen supports large text without layout errors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(running: true, width: 320, textScale: 2));
  });
}
