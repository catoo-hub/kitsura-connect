// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../connect_group.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(connectGroup)
final connectGroupProvider = ConnectGroupProvider._();

final class ConnectGroupProvider
    extends $FunctionalProvider<Group?, Group?, Group?>
    with $Provider<Group?> {
  ConnectGroupProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectGroupProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectGroupHash();

  @$internal
  @override
  $ProviderElement<Group?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Group? create(Ref ref) {
    return connectGroup(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Group? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Group?>(value),
    );
  }
}

String _$connectGroupHash() => r'92b64c1639b9330065b2589d75fcaa0a29a23100';
