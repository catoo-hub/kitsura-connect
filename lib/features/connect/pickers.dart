import 'dart:math';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/views/proxies/tab.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void showProfilesSheet(BuildContext context) {
  showNestedSheet<void>(
    context,
    builder: (_) => const ProfilesView(picker: true),
  );
}

Future<void> showProxiesSheet(BuildContext context, {String? groupName}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (groupName != null) {
    container
        .read(proxiesActionProvider.notifier)
        .updateCurrentGroupName(groupName);
  }
  final query = queryProvider(QueryTag.proxies);
  final pageQuery = container.read(query);
  container.read(query.notifier).value = '';
  try {
    await showNestedSheet<void>(
      context,
      builder: (_) => groupName == null
          ? const ProxiesView(picker: true)
          : _LocationPicker(groupName: groupName),
    );
  } finally {
    container.read(query.notifier).value = pageQuery;
  }
}

class _LocationPicker extends ConsumerStatefulWidget {
  const _LocationPicker({required this.groupName});

  final String groupName;

  @override
  ConsumerState<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends ConsumerState<_LocationPicker> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.appLocalizations;
    final query = ref.watch(queryProvider(QueryTag.proxies));
    final group = ref
        .watch(filterGroupsStateProvider(query, widget.groupName))
        .value
        .firstOrNull;
    final style = ref.watch(proxiesStyleSettingProvider);
    final testing = ref.watch(
      delayTestingGroupsProvider.select(
        (groups) => groups.contains(widget.groupName),
      ),
    );
    final delayTest = IconButtonData(
      glyph: AppGlyphs.bolt,
      tooltip: text.delayTest,
      isLoading: testing,
      onPressed: () => ref
          .read(proxiesActionProvider.notifier)
          .delayTestPageGroup(widget.groupName),
    );
    return Scaffold(
      title: text.proxies,
      primaryAction: delayTest,
      searchActions: [delayTest],
      searchState: AppBarSearchState(
        onSearch: (value) =>
            ref.read(queryProvider(QueryTag.proxies).notifier).value = value,
      ),
      body: Builder(
        builder: (context) => NullStatusSwitcher(
          isEmpty: group == null,
          isSearching: SearchQuery(query).isNotEmpty,
          nullStatus: NullStatus(
            illustration: NullStatusIllustration.proxies,
            label: text.nullTip(text.proxies),
          ),
          child: group == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(top: context.contentTopPadding),
                  child: WidthBuilder(
                    builder: (_, width) => ProxyGroupView(
                      group: group,
                      controller: _controller,
                      columns: getProxiesColumns(
                        max(width - 32, 0),
                        style.layout,
                      ),
                      cardType: style.cardType,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
