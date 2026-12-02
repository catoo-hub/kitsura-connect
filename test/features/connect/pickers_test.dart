import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connect/pickers.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/connect_group.dart';
import 'package:fl_clash/providers/connection_protection.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/proxies/card.dart';
import 'package:fl_clash/views/proxies/tab.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

class _RecordingProxiesAction extends ProxiesAction {
  final selections = <(String, String)>[];

  @override
  void build() {}

  @override
  void changeProxyDebounce(String groupName, String proxyName) {
    selections.add((groupName, proxyName));
  }
}

void main() {
  for (final (viewMode, mode, hiddenTarget) in [
    (ViewMode.mobile, Mode.rule, false),
    (ViewMode.desktop, Mode.rule, false),
    (ViewMode.desktop, Mode.rule, true),
    (ViewMode.desktop, Mode.global, false),
  ]) {
    testWidgets(
      'the $viewMode picker follows $mode with hidden=$hiddenTarget',
      (tester) async {
        final size = viewMode == ViewMode.mobile
            ? const Size(390, 800)
            : const Size(1000, 800);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const baseGroups = [
          Group(
            name: 'Sites',
            type: GroupType.Selector,
            hidden: false,
            all: [Proxy(name: 'Finland', type: 'Shadowsocks')],
          ),
          Group(
            name: 'Other sites',
            type: GroupType.Selector,
            hidden: false,
            now: 'Smart',
            all: [
              Proxy(name: 'Smart', type: 'URLTest'),
              Proxy(name: 'Finland', type: 'Shadowsocks'),
              Proxy(name: 'DIRECT', type: 'Direct'),
            ],
          ),
          Group(
            name: 'GLOBAL',
            type: GroupType.Selector,
            hidden: true,
            now: 'Smart',
            all: [
              Proxy(name: 'Smart', type: 'URLTest'),
              Proxy(name: 'Finland', type: 'Shadowsocks'),
              Proxy(name: 'DIRECT', type: 'Direct'),
            ],
          ),
          Group(
            name: 'Smart',
            type: GroupType.URLTest,
            hidden: true,
            now: 'Finland',
            all: [Proxy(name: 'Finland', type: 'Shadowsocks')],
          ),
        ];
        final groups = [
          for (final group in baseGroups)
            group.name == 'Other sites'
                ? group.copyWith(hidden: hiddenTarget)
                : group,
        ];
        final profile = Profile.normal();
        final container = ProviderContainer(
          overrides: [
            profilesProvider.overrideWith(() => TestProfiles([profile])),
            currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
            connectionProtectionEnabledProvider.overrideWithValue(true),
            groupsProvider.overrideWithValue(groups),
            activeRulesProvider.overrideWith(
              (_) async => RuleTable.fromJson({
                'rules': [
                  {'type': 'Match', 'payload': '', 'target': 'Other sites'},
                ],
              }),
            ),
            viewModeProvider.overrideWithValue(viewMode),
            proxiesActionProvider.overrideWith(_RecordingProxiesAction.new),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container.read(viewSizeProvider.notifier).update((_) => size);
        container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mode: mode));
        container.listen(connectGroupProvider, (_, _) {});
        await container.read(activeRulesProvider.future);
        final target = mode == Mode.global ? 'GLOBAL' : 'Other sites';
        expect(container.read(connectGroupProvider)?.name, target);
        final query = queryProvider(QueryTag.proxies);
        container.listen(query, (_, _) {});
        container.read(query.notifier).value = 'previous page search';
        Future<void>? opened;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: TestApp(
              locale: const Locale('en'),
              child: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () {
                      opened = showProxiesSheet(
                        context,
                        groupName: container.read(connectGroupProvider)?.name,
                      );
                    },
                    child: const Text('Choose location'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Choose location'));
        await tester.pumpAndSettle();

        expect(container.read(query), isEmpty);
        expect(
          container
              .read(filterGroupsStateProvider(''))
              .value
              .map((g) => g.name),
          ['Sites', if (!hiddenTarget) 'Other sites'],
        );
        expect(find.text('GLOBAL', findRichText: true), findsNothing);
        expect(find.text('Sites', findRichText: true), findsNothing);
        expect(find.text('Other sites', findRichText: true), findsNothing);
        expect(find.byType(ProxyCard), findsNWidgets(3));
        for (final name in ['Smart', 'DIRECT']) {
          await tester.tap(find.text(name, findRichText: true));
          await tester.pumpAndSettle();
        }

        if (viewMode == ViewMode.desktop) {
          await tester.tap(find.byTooltip('Search'));
          await tester.pumpAndSettle();
        }
        await tester.enterText(find.byType(TextField), 'Finland');
        await tester.pumpAndSettle();
        expect(find.byType(ProxyCard), findsOneWidget);
        expect(find.text('Smart', findRichText: true), findsNothing);
        expect(find.text('DIRECT', findRichText: true), findsNothing);
        await tester.tap(find.text('Finland', findRichText: true).first);
        await tester.pumpAndSettle();
        final action =
            container.read(proxiesActionProvider.notifier)
                as _RecordingProxiesAction;
        expect(action.selections, [
          (target, 'Smart'),
          (target, 'DIRECT'),
          (target, 'Finland'),
        ]);

        sheetNavigatorOf(tester.element(find.byType(ProxyGroupView))).pop();
        await tester.pumpAndSettle();
        await opened;
        expect(container.read(query), 'previous page search');
        expect(find.byType(ProxyCard), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
