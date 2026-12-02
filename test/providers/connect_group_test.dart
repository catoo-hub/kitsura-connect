import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/connect_group.dart';
import 'package:fl_clash/providers/connection_protection.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

const _groups = [
  Group(name: 'Streaming', type: GroupType.Selector, hidden: false),
  Group(name: 'Main', type: GroupType.Selector, hidden: false),
  Group(name: 'Smart', type: GroupType.URLTest, hidden: false),
  Group(name: 'Internal', type: GroupType.Selector, hidden: true),
  Group(name: 'GLOBAL', type: GroupType.Selector, hidden: true),
];

RuleTable _rules(String target) => RuleTable.fromJson({
  'rules': [
    {'type': 'Domain', 'payload': 'video.example', 'target': 'Streaming'},
    {'type': 'Match', 'payload': '', 'target': target},
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerFor({
    Mode mode = Mode.rule,
    String target = 'Main',
    bool protected = false,
  }) {
    final container = ProviderContainer(
      overrides: [
        connectionProtectionEnabledProvider.overrideWithValue(protected),
        groupsProvider.overrideWithBuild((_, _) => _groups),
        patchClashConfigProvider.overrideWithBuild(
          (_, _) => PatchClashConfig(mode: mode),
        ),
        activeRulesProvider.overrideWith((_) async => _rules(target)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(connectGroupProvider, (_, _) {});
    return container;
  }

  test(
    'selects the applied MATCH group even when another selector is first',
    () async {
      final container = containerFor();
      expect(container.read(connectGroupProvider), isNull);
      await container.read(activeRulesProvider.future);
      expect(container.read(connectGroupProvider)?.name, 'Main');
    },
  );

  test(
    'a Smart group can be the default route without a manual selector',
    () async {
      final container = containerFor(target: 'Smart');
      await container.read(activeRulesProvider.future);
      expect(container.read(connectGroupProvider)?.name, 'Smart');
    },
  );

  test('global mode selects GLOBAL regardless of rule order', () {
    final container = containerFor(mode: Mode.global);
    expect(container.read(connectGroupProvider)?.name, 'GLOBAL');
  });

  test('protection preserves the configured mode and MATCH group', () async {
    for (final mode in Mode.values) {
      final container = containerFor(mode: mode, protected: true);
      await container.read(activeRulesProvider.future);
      expect(container.read(connectGroupProvider)?.name, switch (mode) {
        Mode.rule => 'Main',
        Mode.global => 'GLOBAL',
        Mode.direct => null,
      });
    }
  });

  test('a hidden MATCH group still owns the main location picker', () async {
    final container = containerFor(target: 'Internal', protected: true);
    await container.read(activeRulesProvider.future);
    expect(container.read(connectGroupProvider)?.name, 'Internal');
    expect(
      container
          .read(visibleGroupsStateProvider)
          .value
          .map((group) => group.name),
      isNot(contains('Internal')),
    );
    expect(
      container
          .read(filterGroupsStateProvider('', 'Internal'))
          .value
          .single
          .name,
      'Internal',
    );
  });

  test(
    'a config apply refreshes the group from the new effective rules',
    () async {
      var target = 'Main';
      final container = ProviderContainer(
        overrides: [
          connectionProtectionEnabledProvider.overrideWithValue(false),
          groupsProvider.overrideWithBuild((_, _) => _groups),
          activeRulesProvider.overrideWith((_) async => _rules(target)),
        ],
      );
      addTearDown(container.dispose);
      container.listen(connectGroupProvider, (_, _) {});
      await container.read(activeRulesProvider.future);
      expect(container.read(connectGroupProvider)?.name, 'Main');

      target = 'Smart';
      container.invalidate(activeRulesProvider);
      await container.read(activeRulesProvider.future);
      expect(container.read(connectGroupProvider)?.name, 'Smart');
    },
  );

  test(
    'direct mode and non-group routes never select an unrelated group',
    () async {
      final direct = containerFor(mode: Mode.direct);
      expect(direct.read(connectGroupProvider), isNull);
      for (final target in ['DIRECT', 'Missing', 'Individual node']) {
        final container = containerFor(target: target);
        await container.read(activeRulesProvider.future);
        expect(container.read(connectGroupProvider), isNull);
      }
    },
  );
}
