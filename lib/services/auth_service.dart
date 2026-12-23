import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../config/release_config.dart';
import 'storage_stub.dart' if (dart.library.io) 'storage_io.dart';

/// Pure-offline identity service for AquaSort Offline V1.
///
/// Removes `firebase_auth` dependencies for V1 while preserving deterministic
/// local offline UID behavior for storage isolation and queue unit tests.
class AuthService extends ChangeNotifier {
  static final AuthService instance = AuthService._internal();
  factory AuthService() => instance;
  AuthService._internal();

  static const String storageFileName = 'aquasort_auth.json';

  String? _cachedLocalUid;
  String? _offlineFallbackUid;
  int _offlineUidSequence = 0;
  StorageAdapter _storage = getStorageAdapter(fileName: storageFileName);
  bool? _mockIsAuthenticated;
  String? _mockIdToken;
  String? Function(bool forceRefresh)? _mockTokenProvider;
  bool _hasStorageOverrideForTesting = false;

  @visibleForTesting
  void setStorageForTesting(StorageAdapter storage) {
    _storage = storage;
    _hasStorageOverrideForTesting = true;
  }

  @visibleForTesting
  void setMockUidForTesting(String? uid) {
    _cachedLocalUid = uid;
    if (uid == null) {
      _offlineFallbackUid = null;
    }
    notifyListeners();
  }

  @visibleForTesting
  void clearForTesting() {
    _cachedLocalUid = null;
    _offlineFallbackUid = null;
    _mockIsAuthenticated = null;
    _mockIdToken = null;
    _mockTokenProvider = null;
    notifyListeners();
  }

  @visibleForTesting
  Future<void> reloadForTesting() async {
    _cachedLocalUid = null;
    _offlineFallbackUid = null;
    await initialize();
  }

  @visibleForTesting
  void setMockIsAuthenticatedForTesting(bool? isAuthenticated) {
    _mockIsAuthenticated = isAuthenticated;
    notifyListeners();
  }

  @visibleForTesting
  void setMockIdTokenForTesting(String? token) {
    _mockIdToken = token;
  }

  @visibleForTesting
  void setMockTokenProviderForTesting(
    String? Function(bool forceRefresh)? provider,
  ) {
    _mockTokenProvider = provider;
  }

  /// No Firebase Auth user exists in Offline V1.
  Object? get currentUser => null;

  /// Returns a deterministic locally cached offline UID.
  String get currentUid {
    if (_cachedLocalUid != null && _cachedLocalUid!.isNotEmpty) {
      return _cachedLocalUid!;
    }
    final fallback = _offlineFallbackUid ?? _generateOfflineUid();
    _offlineFallbackUid = fallback;
    _cachedLocalUid = fallback;
    return fallback;
  }

  String _generateOfflineUid() {
    _offlineUidSequence++;
    return 'player_offline_${DateTime.now().microsecondsSinceEpoch}_$_offlineUidSequence';
  }

  bool get isAuthenticated => _mockIsAuthenticated ?? false;

  bool get isAnonymous => true;

  Future<void> initialize() async {
    if (!ReleaseConfig.enableFirebase &&
        !ReleaseConfig.enableOnlineSync &&
        !_hasStorageOverrideForTesting) {
      return;
    }

    await _loadCachedUid();
  }

  Future<Object?> signInAnonymously() async {
    return null;
  }

  Future<String?> getIdToken({bool forceRefresh = false}) async {
    if (_mockTokenProvider != null) {
      return _mockTokenProvider!(forceRefresh);
    }
    return _mockIdToken;
  }

  Future<void> _loadCachedUid() async {
    try {
      final raw = await _storage.load();
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final savedUid = decoded['cachedUid'];
            if (savedUid is String && savedUid.isNotEmpty) {
              _cachedLocalUid = savedUid;
            }
            final savedOffline = decoded['offlineFallbackUid'];
            if (savedOffline is String && savedOffline.isNotEmpty) {
              _offlineFallbackUid = savedOffline;
            }
          }
        } catch (_) {
          // Ignore malformed auth file content and regenerate below.
        }
      }

      if (_cachedLocalUid == null || _cachedLocalUid!.isEmpty) {
        final fallback =
            (_offlineFallbackUid != null && _offlineFallbackUid!.isNotEmpty)
                ? _offlineFallbackUid!
                : _generateOfflineUid();
        _offlineFallbackUid = fallback;
        _cachedLocalUid = fallback;
        await _persistAuthState();
      }
    } catch (_) {}
  }

  Future<void> _persistAuthState() async {
    try {
      final payload = <String, dynamic>{
        if (_cachedLocalUid != null && _cachedLocalUid!.isNotEmpty)
          'cachedUid': _cachedLocalUid,
        if (_offlineFallbackUid != null && _offlineFallbackUid!.isNotEmpty)
          'offlineFallbackUid': _offlineFallbackUid,
      };
      await _storage.save(jsonEncode(payload));
    } catch (e) {
      debugPrint('AuthService: Failed to persist auth state: $e');
    }
  }
}
