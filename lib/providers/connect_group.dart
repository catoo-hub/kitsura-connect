import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/connection_protection.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/connect_group.g.dart';

@riverpod
Group? connectGroup(Ref ref) {
  final mode = ref.watch(connectionProtectionEnabledProvider)
      ? Mode.global
      : ref.watch(patchClashConfigProvider.select((state) => state.mode));
  final target = switch (mode) {
    Mode.global => 'GLOBAL',
    Mode.rule => ref.watch(activeRulesProvider).asData?.value.matchTarget,
    Mode.direct => null,
  };
  if (target == null) {
    return null;
  }
  return ref.watch(currentGroupsStateProvider).value.getGroup(target);
}
