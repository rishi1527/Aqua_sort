import 'dart:async';

import 'package:flutter/foundation.dart';

/// Possible results from a rewarded ad presentation attempt.
enum RewardedAdResult {
  rewardEarned,
  skipped,
  failed,
  unavailable,
}

abstract class RewardedAdProvider {
  bool get isAdAvailable;
  Future<RewardedAdResult> showRewardedAd();
}

abstract class LoadedRewardedAdHandle {
  Future<void> show({
    required VoidCallback onUserEarnedReward,
    required VoidCallback onAdShowed,
    required VoidCallback onAdDismissed,
    required void Function(String errorMessage) onAdFailedToShow,
  });

  Future<void> dispose();
}

typedef RewardedAdLoader = void Function({
  required String adUnitId,
  required void Function(LoadedRewardedAdHandle ad) onAdLoaded,
  required void Function(String errorMessage) onAdFailedToLoad,
});

typedef MobileAdsSdkInitializer = Future<void> Function();

class PlaceholderRewardedAdProvider implements RewardedAdProvider {
  const PlaceholderRewardedAdProvider();

  @override
  bool get isAdAvailable => false;

  @override
  Future<RewardedAdResult> showRewardedAd() async {
    return RewardedAdResult.unavailable;
  }
}

/// Offline V1 no-op rewarded ad service (zero AdMob SDK dependencies).
class RewardedAdService extends ChangeNotifier {
  RewardedAdService._();
  static final RewardedAdService instance = RewardedAdService._();

  static const String disabledAdUnitId = '';

  RewardedAdProvider _provider = const PlaceholderRewardedAdProvider();
  bool _platformSupportedOverride = false;

  bool get isSdkInitialized => false;
  bool get hasInitAttempted => false;
  bool get isInitialized => false;
  bool get isPresenting => false;
  bool get isRewardedAdLoading => false;
  String get activeAdUnitId => disabledAdUnitId;

  @visibleForTesting
  RewardedAdProvider get activeProviderForTesting => _provider;

  bool get isAdAvailable => false;

  bool get isSupportedPlatformOverrideForTesting => _platformSupportedOverride;

  Future<bool> ensureSdkInitialized() async => false;

  Future<bool> initialize() async => false;

  void preloadIfNeeded() {}

  Future<RewardedAdResult> showRewardedAd() async =>
      RewardedAdResult.unavailable;

  Future<RewardedAdResult> showExtraTimeAd() async =>
      RewardedAdResult.unavailable;

  @visibleForTesting
  void configureGoogleAdsForTesting({
    MobileAdsSdkInitializer? sdkInitializer,
    RewardedAdLoader? adLoader,
    Duration Function(int failureCount)? retryDelayBuilder,
    bool? isSupportedPlatform,
  }) {
    _platformSupportedOverride = isSupportedPlatform ?? false;
  }

  @visibleForTesting
  void setProviderForTesting(RewardedAdProvider provider) {
    _provider = provider;
    notifyListeners();
  }

  @visibleForTesting
  void resetProvider() {
    _platformSupportedOverride = false;
    _provider = const PlaceholderRewardedAdProvider();
    notifyListeners();
  }

  @visibleForTesting
  void resetProviderForTesting() => resetProvider();
}
