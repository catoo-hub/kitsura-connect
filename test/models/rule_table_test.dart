import 'package:fl_clash/models/rule_table.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps the first unconditional route from the applied rule table', () {
    final table = RuleTable.fromJson({
      'rules': [
        {'type': 'Domain', 'payload': 'video.example', 'target': 'Streaming'},
        {'type': 'Match', 'payload': '', 'target': 'Main'},
        {'type': 'Match', 'payload': '', 'target': 'Unreachable'},
      ],
    });
    expect(table.matchTarget, 'Main');
    expect(table.holds(0, type: 'Domain', payload: 'video.example'), isTrue);
    expect(table.holds(1, type: 'Match', payload: ''), isTrue);
    expect(table.length, 3);
  });

  test('no unconditional route does not invent a proxy group', () {
    expect(
      RuleTable.fromJson({
        'rules': [
          {'type': 'Domain', 'payload': 'video.example', 'target': 'Streaming'},
        ],
      }).matchTarget,
      isNull,
    );
  });
}
