import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../config/release_config.dart';

/// Pure-Dart banner dimensions replacing `google_mobile_ads` [AdSize] in Offline V1.
@immutable
class AdSize {
  final int width;
  final int height;

  const AdSize({required this.width, required this.height});

  static const AdSize banner = AdSize(width: 320, height: 50);
}

/// Lightweight handle interface kept for API/test compatibility while ads are disabled.
abstract class LoadedBannerAdHandle {
  double get width;
  double get height;
  Widget buildWidget(BuildContext context);
  Future<void> dispose();
}

typedef BannerAdSizeResolver = Future<AdSize?> Function(int widthDp);

typedef BannerAdLoader = Future<void> Function({
  required String adUnitId,
  required AdSize size,
  required void Function(LoadedBannerAdHandle ad) onAdLoaded,
  required void Function(String errorMessage) onAdFailedToLoad,
});

/// Offline V1 no-op coordinator replacing `google_mobile_ads` banners.
class BannerAdService extends ChangeNotifier {
  BannerAdService._();
  static final BannerAdService instance = BannerAdService._();

  static const String disabledAdUnitId = '';
  static const AdSize standardBannerSize = AdSize.banner;

  BannerAdSizeResolver? _sizeResolverForTesting;
  BannerAdLoader? _adLoaderForTesting;
  bool? _platformSupportedOverrideForTesting;
  bool _enabled = ReleaseConfig.enableAds;

  String get activeAdUnitId => disabledAdUnitId;
  bool get isEnabled => ReleaseConfig.enableAds && _enabled;

  bool get hasTestOverrides =>
      _sizeResolverForTesting != null || _adLoaderForTesting != null;

  bool get isSupportedPlatform {
    final override = _platformSupportedOverrideForTesting;
    if (override != null) return override;
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  Future<AdSize?> resolveBannerSize(int widthDp) async {
    final resolver = _sizeResolverForTesting;
    if (resolver != null) return resolver(widthDp);
    return standardBannerSize;
  }

  Future<AdSize?> resolveAdaptiveSize(int widthDp) =>
      resolveBannerSize(widthDp);

  Future<void> loadBanner({
    required AdSize size,
    required void Function(LoadedBannerAdHandle ad) onAdLoaded,
    required void Function(String errorMessage) onAdFailedToLoad,
  }) async {
    onAdFailedToLoad('Banner ads are disabled in Offline V1.');
  }

  @visibleForTesting
  void configureForTesting({
    BannerAdSizeResolver? sizeResolver,
    BannerAdLoader? adLoader,
    bool? isSupportedPlatform,
    bool enabled = true,
  }) {
    _sizeResolverForTesting = sizeResolver;
    _adLoaderForTesting = adLoader;
    _platformSupportedOverrideForTesting = isSupportedPlatform;
    _enabled = false;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTesting() {
    _sizeResolverForTesting = null;
    _adLoaderForTesting = null;
    _platformSupportedOverrideForTesting = null;
    _enabled = ReleaseConfig.enableAds;
    notifyListeners();
  }
}
