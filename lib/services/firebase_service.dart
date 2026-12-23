import 'package:flutter/foundation.dart';

/// Offline V1 stub for Firebase initialization.
///
/// The real Firebase implementation is preserved in the non-compiled V2 archive;
/// Offline V1 bundles no Firebase SDK dependencies and keeps initialization off.
class FirebaseService {
  static bool _initialized = false;
  static Object? _initError;

  static bool get isInitialized => _initialized;
  static Object? get initError => _initError;

  @visibleForTesting
  static void setInitializedForTesting(bool value, {Object? error}) {
    _initialized = value;
    _initError = error;
  }

  static Future<bool> initialize() async {
    _initialized = false;
    _initError = null;
    return false;
  }
}
