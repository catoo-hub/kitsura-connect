// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../connect.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ConnectReady)
final connectReadyProvider = ConnectReadyFamily._();

final class ConnectReadyProvider
    extends $AsyncNotifierProvider<ConnectReady, bool> {
  ConnectReadyProvider._({
    required ConnectReadyFamily super.from,
    required SupportPlatform super.argument,
  }) : super(
         retry: _noRetry,
         name: r'connectReadyProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$connectReadyHash();

  @override
  String toString() {
    return r'connectReadyProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  ConnectReady create() => ConnectReady();

  @override
  bool operator ==(Object other) {
    return other is ConnectReadyProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$connectReadyHash() => r'9695ead078af83c9714ba1bc38e684d95ee6b4f5';

final class ConnectReadyFamily extends $Family
    with
        $ClassFamilyOverride<
          ConnectReady,
          AsyncValue<bool>,
          bool,
          FutureOr<bool>,
          SupportPlatform
        > {
  ConnectReadyFamily._()
    : super(
        retry: _noRetry,
        name: r'connectReadyProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ConnectReadyProvider call(SupportPlatform platform) =>
      ConnectReadyProvider._(argument: platform, from: this);

  @override
  String toString() => r'connectReadyProvider';
}

abstract class _$ConnectReady extends $AsyncNotifier<bool> {
  late final _$args = ref.$arg as SupportPlatform;
  SupportPlatform get platform => _$args;

  FutureOr<bool> build(SupportPlatform platform);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<bool>, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<bool>, bool>,
              AsyncValue<bool>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
