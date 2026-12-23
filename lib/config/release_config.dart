import 'package:flutter/foundation.dart';

/// Central V1 release feature flags for Aqua Sort.
///
/// Disables all AdMob ads, Firebase initialization, and background online sync
/// for the initial offline, ad-free Play Store release while keeping future
/// monetization and online leaderboard capabilities cleanly recoverable.
class ReleaseConfig {
  const ReleaseConfig._();

  /// Disables banner, interstitial, and rewarded ad initialization, loading,
  /// and presentation for V1.
  static const bool enableAds = false;

  /// Disables Firebase app initialization, anonymous sign-in, and Firestore
  /// queries for V1.
  static const bool enableFirebase = false;

  static const bool _baseEnableOnlineSync = false;
  static bool? _onlineSyncOverrideForTesting;

  /// Disables background offline-sync queuing and Cloud Functions calls in V1.
  ///
  /// Compile-time `kDebugMode` ensures release builds always evaluate this to
  /// `false` regardless of test hooks.
  static bool get enableOnlineSync =>
      _baseEnableOnlineSync ||
      (kDebugMode && (_onlineSyncOverrideForTesting ?? false));

  @visibleForTesting
  static void setOnlineSyncOverrideForTesting(bool? value) {
    _onlineSyncOverrideForTesting = value;
  }
}
