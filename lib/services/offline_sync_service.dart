import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../config/release_config.dart';
import '../models/pending_sync_event.dart';
import 'auth_service.dart';
import 'cloud_functions_service.dart';
import 'storage_stub.dart' if (dart.library.io) 'storage_io.dart';

/// Returns the current calendar date string (YYYY-MM-DD) in Asia/Kolkata timezone (UTC+05:30).
String getAsiaKolkataDateString([DateTime? dateTime]) {
  final utc = (dateTime ?? DateTime.now()).toUtc();
  final kolkata = utc.add(const Duration(hours: 5, minutes: 30));
  final y = kolkata.year.toString().padLeft(4, '0');
  final m = kolkata.month.toString().padLeft(2, '0');
  final d = kolkata.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Handler typedef for executing a sync event against Firebase.
typedef SyncEventExecutor = Future<bool> Function(PendingSyncEvent event);

/// Service managing persistent offline queue and idempotent synchronization.
///
/// Features:
/// - Durable queue persisted across app restarts via StorageAdapter.
/// - Deterministic event IDs prevent duplicate rewards on client and server.
/// - Retries safely when network is restored.
/// - Default executor routes events to CloudFunctionsService with region `asia-south1`.
/// - Throttling & concurrency locks prevent duplicate or spamming sync workers.
/// - Bounded retry count (max 5) with persistent dead-letter diagnostics and manual recovery.
/// - Auth guard & UID isolation prevent cross-account reward contamination.
class OfflineSyncService extends ChangeNotifier {
  static final OfflineSyncService instance = OfflineSyncService._internal();
  factory OfflineSyncService() => instance;
  OfflineSyncService._internal();

  static const String storageFileName = 'aquasort_sync_queue.json';
  static const int maxRetries = 5;

  AuthService _auth = AuthService.instance;
  StorageAdapter _storage = getStorageAdapter(fileName: storageFileName);
  StorageAdapter? _legacyStorage = getStorageAdapter();
  final List<PendingSyncEvent> _queue = [];
  final List<PendingSyncEvent> _failedEvents = [];
  bool _isProcessing = false;
  bool _initializedFromStorage = false;
  int _storageGeneration = 0;
  DateTime? _lastSyncAttempt;
  SyncEventExecutor? _customExecutor;
  bool _hasStorageOverrideForTesting = false;

  @visibleForTesting
  void setAuthServiceForTesting(AuthService auth) {
    _auth = auth;
  }

  @visibleForTesting
  void setStorageForTesting(
    StorageAdapter storage, {
    StorageAdapter? legacyStorage,
  }) {
    _storage = storage;
    _legacyStorage = legacyStorage;
    _initializedFromStorage = false;
    _hasStorageOverrideForTesting = true;
    _storageGeneration++;
  }

  @visibleForTesting
  void setExecutorForTesting(SyncEventExecutor? executor) {
    _customExecutor = executor;
  }

  @visibleForTesting
  void clearForTesting() {
    _queue.clear();
    _failedEvents.clear();
    _isProcessing = false;
    _initializedFromStorage = false;
    _lastSyncAttempt = null;
    notifyListeners();
  }

  List<PendingSyncEvent> get pendingEvents => List.unmodifiable(_queue);
  List<PendingSyncEvent> get failedEvents => List.unmodifiable(_failedEvents);
  int get pendingCount => _queue.length;
  bool get isProcessing => _isProcessing;

  void _loadQueuesFromMap(
    Map<String, dynamic> decoded, {
    required bool replaceExisting,
  }) {
    if (decoded['pendingEvents'] is List) {
      if (replaceExisting) {
        _queue.clear();
      }
      for (final item in decoded['pendingEvents'] as List) {
        try {
          final event = PendingSyncEvent.fromJson(
            Map<String, dynamic>.from(item as Map),
          );
          if (!_queue.any((e) => e.eventId == event.eventId)) {
            _queue.add(event);
          }
        } catch (_) {}
      }
    }
    if (decoded['failedEvents'] is List) {
      if (replaceExisting) {
        _failedEvents.clear();
      }
      for (final item in decoded['failedEvents'] as List) {
        try {
          final event = PendingSyncEvent.fromJson(
            Map<String, dynamic>.from(item as Map),
          );
          if (!_failedEvents.any((e) => e.eventId == event.eventId)) {
            _failedEvents.add(event);
          }
        } catch (_) {}
      }
    }
  }

  /// Rescues any `pendingEvents` or `failedEvents` from a legacy shared
  /// `aquasort_savedata.json` map into `aquasort_sync_queue.json` without
  /// touching or modifying `aquasort_savedata.json`.
  Future<bool> migrateFromLegacyData(Map<String, dynamic> legacyData) async {
    final hasLegacyPending = legacyData['pendingEvents'] is List &&
        (legacyData['pendingEvents'] as List).isNotEmpty;
    final hasLegacyFailed = legacyData['failedEvents'] is List &&
        (legacyData['failedEvents'] as List).isNotEmpty;
    if (!hasLegacyPending && !hasLegacyFailed) {
      return true;
    }

    try {
      if (!_initializedFromStorage) {
        final existingRaw = await _storage.load();
        if (existingRaw != null && existingRaw.isNotEmpty) {
          final existingDecoded = jsonDecode(existingRaw);
          if (existingDecoded is Map<String, dynamic>) {
            _loadQueuesFromMap(existingDecoded, replaceExisting: true);
          }
        }
        _initializedFromStorage = true;
      }

      final beforePending = _queue.length;
      final beforeFailed = _failedEvents.length;
      _loadQueuesFromMap(legacyData, replaceExisting: false);

      if (_queue.length != beforePending ||
          _failedEvents.length != beforeFailed) {
        final saved = await _persistQueue();
        if (saved) {
          notifyListeners();
        }
        return saved;
      }
      return true;
    } catch (e) {
      debugPrint('OfflineSyncService: Legacy migration failed: $e');
      return false;
    }
  }

  /// Loads pending queue and dead-letter failed events from local storage.
  Future<void> initialize() async {
    if (!ReleaseConfig.enableOnlineSync && !_hasStorageOverrideForTesting) {
      return;
    }

    final int loadGeneration = _storageGeneration;
    try {
      final raw = await _storage.load();
      if (loadGeneration != _storageGeneration) return;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _loadQueuesFromMap(decoded, replaceExisting: true);
          _initializedFromStorage = true;
          return;
        }
      }

      _initializedFromStorage = true;

      // Read-only fallback migration from pre-separation aquasort_savedata.json
      if (_legacyStorage != null) {
        final legacyRaw = await _legacyStorage!.load();
        if (loadGeneration != _storageGeneration) return;
        if (legacyRaw != null && legacyRaw.isNotEmpty) {
          final legacyDecoded = jsonDecode(legacyRaw);
          if (legacyDecoded is Map<String, dynamic>) {
            await migrateFromLegacyData(legacyDecoded);
          }
        }
      }
    } catch (e) {
      debugPrint('OfflineSyncService: Failed to load pending queue: $e');
    }
  }

  /// Enqueues a new sync event.
  ///
  /// Idempotent: If an event with the same `eventId` already exists in the queue,
  /// it is not duplicated.
  Future<void> enqueue(PendingSyncEvent event) async {
    final existingIndex = _queue.indexWhere((e) => e.eventId == event.eventId);
    if (existingIndex >= 0) {
      debugPrint(
        'OfflineSyncService: Event ${event.eventId} already queued. Skipping duplicate.',
      );
      return;
    }

    _queue.add(event);
    await _persistQueue();
    notifyListeners();
  }

  /// Removes an event from the queue after verified backend completion.
  Future<void> remove(String eventId) async {
    _queue.removeWhere((e) => e.eventId == eventId);
    _failedEvents.removeWhere((e) => e.eventId == eventId);
    await _persistQueue();
    notifyListeners();
  }

  /// Records an execution failure for an event, incrementing retry count if not an auth error.
  Future<void> markFailed(
    String eventId,
    String errorMessage, {
    bool isAuthError = false,
  }) async {
    final index = _queue.indexWhere((e) => e.eventId == eventId);
    if (index >= 0) {
      final updated = _queue[index].copyWith(
        retryCount: isAuthError
            ? _queue[index].retryCount
            : _queue[index].retryCount + 1,
        lastError: errorMessage,
      );
      _queue[index] = updated;

      // Maintain in failed list for diagnostics
      final failedIdx = _failedEvents.indexWhere((e) => e.eventId == eventId);
      if (failedIdx >= 0) {
        _failedEvents[failedIdx] = updated;
      } else {
        _failedEvents.add(updated);
      }

      await _persistQueue();
      notifyListeners();
    }
  }

  /// Recovers all dead-letter failed events, resets their retry count to 0,
  /// returns them to the pending queue, and optionally triggers processing.
  Future<int> retryFailedEvents({bool processImmediately = true}) async {
    if (_failedEvents.isEmpty) return 0;

    final count = _failedEvents.length;
    for (final failed in List<PendingSyncEvent>.from(_failedEvents)) {
      final restored = failed.copyWith(
        retryCount: 0,
        lastError: 'Recovered from dead-letter queue',
      );
      if (!_queue.any((e) => e.eventId == restored.eventId)) {
        _queue.add(restored);
      }
    }
    _failedEvents.clear();
    await _persistQueue();
    notifyListeners();

    if (processImmediately) {
      return await processQueue(force: true);
    }
    return count;
  }

  /// Default production executor routing events to AquaSort Firebase Cloud Functions.
  Future<bool> _defaultExecutor(PendingSyncEvent event) async {
    final functions = CloudFunctionsService.instance;

    switch (event.type) {
      case SyncEventType.levelCompletion:
        final result = await functions.call(
          'submitLevelCompletion',
          {
            'levelId': event.payload['levelId'],
            'movesUsed': event.payload['movesUsed'],
            'stars': event.payload['stars'] ?? 3,
          },
        );
        return result.isConfirmedSuccess;

      case SyncEventType.dailyReward:
        final eventCalendarDate = event.payload['calendarDate'] as String?;
        final currentServerKolkataDate = getAsiaKolkataDateString();

        // DAILY REWARD SEMANTICS:
        // Cloud Functions' claimDailyReward strictly awards for the current Asia/Kolkata date.
        // If an offline event was queued on a previous calendar day, calling claimDailyReward
        // today would accidentally consume and award TODAY's reward instead of the offline day's!
        if (eventCalendarDate != null &&
            eventCalendarDate != currentServerKolkataDate) {
          debugPrint(
            'OfflineSyncService: Daily reward event for $eventCalendarDate is from a past calendar day. '
            'Current Kolkata date is $currentServerKolkataDate. '
            'Discarding expired offline claim to avoid consuming today\'s reward.',
          );
          // Safely acknowledge to prevent burning today's daily reward
          return true;
        }

        final result = await functions.call(
          'claimDailyReward',
          {
            'calendarDate': event.payload['calendarDate'],
          },
        );
        return result.isConfirmedSuccess;

      case SyncEventType.nicknameChange:
        final result = await functions.call(
          'updatePlayerNickname',
          {
            'nickname': event.payload['nickname'],
            if (event.payload['avatarId'] != null)
              'avatarId': event.payload['avatarId'],
          },
        );
        return result.isConfirmedSuccess;

      case SyncEventType.historicalMigration:
        // HISTORICAL MIGRATION SECURITY GATE:
        // Client-submitted level IDs are dropped unless an approved server trust policy is active.
        if (!CloudFunctionsService.isHistoricalMigrationEnabled) {
          debugPrint(
            'OfflineSyncService: Historical migration is safely gated. '
            'Discarding unverified event without server call.',
          );
          return true; // Discard safely so queue is not blocked
        }

        final result = await functions.call(
          'migrateHistoricalProgress',
          {
            'rewardedLevelIds': event.payload['rewardedLevelIds'] ?? [],
          },
        );
        return result.isConfirmedSuccess;
    }
  }

  /// Processes all pending events in FIFO order using the configured executor.
  ///
  /// Concurrency & Throttling:
  /// - Concurrency lock (`_isProcessing`) prevents multiple simultaneous workers.
  /// - Throttling prevents spamming when called rapidly from multiple lifecycle hooks.
  /// - Use `force: true` for explicit user retry actions.
  Future<int> processQueue({
    SyncEventExecutor? executor,
    bool force = false,
  }) async {
    if (_isProcessing || _queue.isEmpty) return 0;

    final exec = executor ?? _customExecutor ?? _defaultExecutor;
    final isDefaultExecutor = (executor == null && _customExecutor == null);

    if (isDefaultExecutor &&
        !ReleaseConfig.enableOnlineSync &&
        CloudFunctionsService.instance.isUsingDefaultHttpTransport) {
      return 0;
    }

    // 1. AUTH GUARD:
    // When dispatching over network using default Cloud Functions executor,
    // do not process queue unless Firebase authentication is ready.
    // Do not increment retries for events when auth is unavailable.
    if (isDefaultExecutor && !_auth.isAuthenticated) {
      debugPrint(
        'OfflineSyncService: Authentication not ready. Skipping sync without incrementing retries.',
      );
      return 0;
    }

    final now = DateTime.now();
    if (isDefaultExecutor && !force && _lastSyncAttempt != null) {
      if (now.difference(_lastSyncAttempt!) < const Duration(seconds: 3)) {
        return 0;
      }
    }
    _lastSyncAttempt = now;
    _isProcessing = true;
    notifyListeners();

    final activeUid = _auth.currentUid;
    int processedCount = 0;
    final List<PendingSyncEvent> snapshot = List.from(_queue);

    for (final event in snapshot) {
      // 2. UID ISOLATION:
      // When dispatching over network using default Cloud Functions executor,
      // verify each event UID matches the authenticated Firebase UID.
      // Never send Player A's event using Player B's token.
      // Retain mismatched events safely for their original account.
      if (isDefaultExecutor && event.uid != activeUid) {
        debugPrint(
          'OfflineSyncService: Event ${event.eventId} belongs to UID "${event.uid}", '
          'but active UID is "$activeUid". Retaining event for original account.',
        );
        continue;
      }

      // Exponential backoff check: skip if recently failed and cooldown active
      // Scoped to default production network executor so unit-test executors are not artificially delayed
      if (isDefaultExecutor && event.retryCount > 0 && !force) {
        final backoffSeconds = math.min(60, 2 << event.retryCount);
        final elapsed = now.difference(event.createdAt).inSeconds;
        if (elapsed < backoffSeconds && event.retryCount < maxRetries) {
          continue;
        }
      }

      try {
        final success = await exec(event);
        if (success) {
          await remove(event.eventId);
          processedCount++;
        } else {
          // If auth became unavailable during execution, do not increment retry count
          if (!_auth.isAuthenticated) {
            await markFailed(
              event.eventId,
              'Authentication unavailable during sync',
              isAuthError: true,
            );
            continue;
          }

          if (event.retryCount + 1 >= maxRetries) {
            debugPrint(
              'OfflineSyncService: Event ${event.eventId} exceeded max retries ($maxRetries). Moving to dead-letter.',
            );
            final deadLetterEvent = event.copyWith(
              retryCount: event.retryCount + 1,
              lastError:
                  'Max retries exceeded ($maxRetries). Retired to dead-letter.',
            );
            _failedEvents.removeWhere((e) => e.eventId == event.eventId);
            _failedEvents.add(deadLetterEvent);
            _queue.removeWhere((e) => e.eventId == event.eventId);
            await _persistQueue();
            notifyListeners();
          } else {
            await markFailed(event.eventId, 'Execution returned false');
          }
        }
      } catch (e) {
        if (!_auth.isAuthenticated) {
          await markFailed(
            event.eventId,
            'Authentication exception: $e',
            isAuthError: true,
          );
          continue;
        }

        if (event.retryCount + 1 >= maxRetries) {
          debugPrint(
            'OfflineSyncService: Event ${event.eventId} failed with permanent exception: $e. Retiring.',
          );
          final deadLetterEvent = event.copyWith(
            retryCount: event.retryCount + 1,
            lastError: 'Permanent exception: $e',
          );
          _failedEvents.removeWhere((e) => e.eventId == event.eventId);
          _failedEvents.add(deadLetterEvent);
          _queue.removeWhere((e) => e.eventId == event.eventId);
          await _persistQueue();
          notifyListeners();
        } else {
          await markFailed(event.eventId, e.toString());
        }
      }
    }

    _isProcessing = false;
    notifyListeners();
    return processedCount;
  }

  Future<bool> _persistQueue() async {
    try {
      final data = {
        'pendingEvents': _queue.map((e) => e.toJson()).toList(),
        'failedEvents': _failedEvents.map((e) => e.toJson()).toList(),
      };
      await _storage.save(jsonEncode(data));
      return true;
    } catch (e) {
      debugPrint('OfflineSyncService: Failed to save queue: $e');
      return false;
    }
  }
}