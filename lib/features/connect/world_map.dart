import 'dart:convert';
import 'dart:math' as math;

import 'package:fl_clash/common/context.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

class ConnectWorldMap extends StatefulWidget {
  const ConnectWorldMap({super.key, this.countryCode});

  final String? countryCode;

  @override
  State<ConnectWorldMap> createState() => _ConnectWorldMapState();
}

class _ConnectWorldMapState extends State<ConnectWorldMap> {
  late final _map = ConnectMapData.load();

  @override
  Widget build(BuildContext context) {
    final dark = context.colorScheme.brightness == Brightness.dark;
    return FutureBuilder<ConnectMapData>(
      future: _map,
      builder: (context, snapshot) {
        final countries = snapshot.data?._countries ?? const <_Country>[];
        final selected = countries
            .where((country) => country.code == widget.countryCode)
            .firstOrNull;
        return RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _WorldPainter(
                  countries: countries,
                  selected: selected,
                  dark: dark,
                ),
              ),
              if (selected != null)
                Align(
                  alignment: const Alignment(0, -0.25),
                  child: Semantics(
                    label: context.appLocalizations.connectExitCountry(
                      selected.code,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: const ShapeDecoration(
                            color: Color(0xFFFF494F),
                            shape: AppShape.circle,
                            shadows: [
                              BoxShadow(
                                color: Color(0x35FF494F),
                                blurRadius: 10,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: const ShapeDecoration(
                            color: Color(0xFF0868F9),
                            shape: AppShape.sm,
                          ),
                          child: Text(
                            context.appLocalizations.connectExitCountry(
                              selected.code,
                            ),
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: const Color(0xFFFFFFFF)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class ConnectMapData {
  const ConnectMapData._(this._countries);

  static Future<ConnectMapData>? _loaded;

  static Future<ConnectMapData> load() => _loaded ??= _load();

  static Future<ConnectMapData> _load() async {
    final json =
        jsonDecode(
              await rootBundle.loadString('assets/data/connect_world.json'),
            )
            as Map<String, dynamic>;
    return ConnectMapData._([
      for (final country in json['countries'] as List)
        _Country.fromJson(country as Map<String, dynamic>),
    ]);
  }

  final List<_Country> _countries;

  void paint(Canvas canvas, Size size, {required bool dark}) {
    _WorldPainter(
      countries: _countries,
      selected: null,
      dark: dark,
    ).paint(canvas, size);
  }
}

Offset _project(List<dynamic> point) {
  final latitude = (point[1] as num).clamp(-80, 84) * math.pi / 180;
  return Offset(
    (point[0] as num).toDouble(),
    -math.log(math.tan(math.pi / 4 + latitude / 2)) * 180 / math.pi,
  );
}

class _Country {
  const _Country(this.code, this.center, this.path);

  factory _Country.fromJson(Map<String, dynamic> json) {
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final ring in json['rings'] as List) {
      path.addPolygon([
        for (final point in ring as List) _project(point as List),
      ], true);
    }
    return _Country(
      json['code'] as String,
      _project(json['label'] as List),
      path,
    );
  }

  final String code;
  final Offset center;
  final Path path;
}

class _WorldPainter extends CustomPainter {
  const _WorldPainter({
    required this.countries,
    required this.selected,
    required this.dark,
  });

  final List<_Country> countries;
  final _Country? selected;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final selected = this.selected;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(
      dark ? const Color(0xFF262A30) : const Color(0xFFD4D5D6),
      BlendMode.src,
    );
    final scale = size.width / (selected == null ? 145 : 85);
    final center = selected?.center ?? _project([-35, 36]);
    canvas.translate(size.width / 2, size.height * 0.375 - 20);
    canvas.scale(scale);
    canvas.translate(-center.dx, -center.dy);
    final land = Paint()
      ..color = dark ? const Color(0xFF343A43) : const Color(0xFFE6E7E8);
    final border = Paint()
      ..color = dark ? const Color(0xFF626A76) : const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8 / scale;
    for (final country in countries) {
      canvas.drawPath(country.path, land);
      canvas.drawPath(country.path, border);
    }
    if (selected != null) {
      canvas.drawPath(
        selected.path,
        Paint()
          ..color = dark ? const Color(0xFF5C5148) : const Color(0xFFFFEBD3),
      );
      canvas.drawPath(selected.path, border);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WorldPainter oldDelegate) =>
      countries != oldDelegate.countries ||
      selected != oldDelegate.selected ||
      dark != oldDelegate.dark;
}
