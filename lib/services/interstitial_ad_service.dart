import 'dart:async';

import 'package:flutter/foundation.dart';

/// Possible outcomes of attempting to present an interstitial ad.
enum InterstitialAdResult {
  shown,
  failed,
  unavailable,
  blockedByRewarded,
  duplicate,
}

abstract class InterstitialAdProvider {
  bool get isAdAvailable;
  Future<InterstitialAdResult> showInterstitialAd();
}

abstract class LoadedInterstitialAdHandle {
  Future<void> show({
    required VoidCallback onAdShowed,
    required VoidCallback onAdDismissed,
    required void Function(String errorMessage) onAdFailedToShow,
  });

  Future<void> dispose();
}

typedef InterstitialAdLoader = void Function({
  required String adUnitId,
  required void Function(LoadedInterstitialAdHandle ad) onAdLoaded,
  required void Function(String errorMessage) onAdFailedToLoad,
});

class PlaceholderInterstitialAdProvider implements InterstitialAdProvider {
  const PlaceholderInterstitialAdProvider();

  @override
  bool get isAdAvailable => false;

  @override
  Future<InterstitialAdResult> showInterstitialAd() async {
    return InterstitialAdResult.unavailable;
  }
}

/// Offline V1 no-op interstitial ad service (zero AdMob SDK dependencies).
class InterstitialAdService extends ChangeNotifier {
  InterstitialAdService._();
  static final InterstitialAdService instance = InterstitialAdService._();

  static const String disabledAdUnitId = '';

  InterstitialAdProvider _provider = const PlaceholderInterstitialAdProvider();
  final Set<String> _processedCompletionIds = <String>{};

  bool get isInitialized => false;
  bool get isPresenting => false;
  String get activeAdUnitId => disabledAdUnitId;

  @visibleForTesting
  InterstitialAdProvider get activeProviderForTesting => _provider;

  bool get isAdAvailable => false;

  Future<bool> initialize() async => false;

  void preloadIfNeeded() {}

  bool canShowForCompletion(String? completionId) => false;

  Future<InterstitialAdResult> showAfterLevelCompletion({
    required String completionId,
  }) async =>
      InterstitialAdResult.unavailable;

  @visibleForTesting
  bool hasProcessedCompletionForTesting(String completionId) =>
      _processedCompletionIds.contains(completionId);

  @visibleForTesting
  void configureGoogleAdsForTesting({
    InterstitialAdLoader? adLoader,
    Duration Function(int failureCount)? retryDelayBuilder,
    bool? isSupportedPlatform,
  }) {}

  @visibleForTesting
  void setProviderForTesting(InterstitialAdProvider provider) {
    _provider = provider;
    notifyListeners();
  }

  @visibleForTesting
  void resetProviderForTesting() {
    _processedCompletionIds.clear();
    _provider = const PlaceholderInterstitialAdProvider();
    notifyListeners();
  }
}
