import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:water_sort_game/models/pending_sync_event.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/cloud_functions_service.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';

/// In-memory mock callable transport for testing CloudFunctionsService
/// without making real network calls.
class MockCallableTransport implements CallableTransport {
  Future<CallableHttpResponse> Function(
    Uri uri,
    Map<String, String> headers,
    String body,
  )? onPost;

  final List<Map<String, dynamic>> recordedCalls = [];

  @override
  Future<CallableHttpResponse> post({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
  }) async {
    recordedCalls.add({
      'uri': uri,
      'headers': headers,
      'body': jsonDecode(body),
    });

    if (onPost != null) {
      return await onPost!(uri, headers, body);
    }

    return CallableHttpResponse(
      jsonEncode({'result': {'success': true}}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AquaSort — Production Readiness Task 2.2: Offline Sync Tests', () {
    late OfflineSyncService syncService;
    late CloudFunctionsService cloudFunctions;
    late AuthService authService;
    late MockCallableTransport mockTransport;
    late InMemoryStorageAdapter syncStorage;

    setUp(() {
      syncService = OfflineSyncService.instance;
      cloudFunctions = CloudFunctionsService.instance;
      authService = AuthService.instance;

      mockTransport = MockCallableTransport();
      syncStorage = InMemoryStorageAdapter();

      syncService.setStorageForTesting(syncStorage);
      syncService.clearForTesting();
      syncService.setExecutorForTesting(null); // Use defaultExecutor

      cloudFunctions.setTransportForTesting(mockTransport);
      CloudFunctionsService.isHistoricalMigrationEnabled = false;

      authService.setStorageForTesting(InMemoryStorageAdapter());
      authService.setMockUidForTesting('test_user_uid_101');
      authService.setMockIsAuthenticatedForTesting(true);
      authService.setMockIdTokenForTesting('mock_valid_token_101');
      authService.setMockTokenProviderForTesting(null);

      syncService.setAuthServiceForTesting(authService);
      cloudFunctions.setAuthServiceForTesting(authService);
    });

    test('1. Queue success removes event from OfflineSyncService', () async {
      mockTransport.onPost = (uri, headers, body) async {
        expect(uri.path, contains('/submitLevelCompletion'));
        expect(headers['Authorization'], equals('Bearer mock_valid_token_101'));
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        expect(decoded['data']['levelId'], equals(5));
        expect(decoded['data']['movesUsed'], equals(12));
        expect(decoded['data']['stars'], equals(3));

        return CallableHttpResponse(
          jsonEncode({
            'result': {
              'success': true,
              'alreadyRewarded': false,
              'lifetimeCoins': 250,
            }
          }),
          200,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_lvl_5',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 5, 'movesUsed': 12, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(1));
      expect(syncService.pendingCount, equals(0));
      expect(mockTransport.recordedCalls.length, equals(1));
    });

    test('2. Temporary failure (network exception) retains event and increments retryCount', () async {
      mockTransport.onPost = (uri, headers, body) async {
        throw const SocketException('Connection refused / offline mode');
      };

      final event = PendingSyncEvent(
        eventId: 'evt_lvl_temp_fail',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 6, 'movesUsed': 15, 'stars': 2},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(0));
      expect(syncService.pendingCount, equals(1));
      expect(syncService.pendingEvents.first.retryCount, equals(1));
      expect(syncService.pendingEvents.first.lastError, contains('Execution returned false'));
    });

    test('3. Temporary failure (HTTP 503 UNAVAILABLE) retains event and increments retryCount', () async {
      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({
            'error': {
              'status': 'UNAVAILABLE',
              'message': 'Cloud Functions backend is currently overloaded.',
            }
          }),
          503,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_lvl_503',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 7, 'movesUsed': 11, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(0));
      expect(syncService.pendingCount, equals(1));
      expect(syncService.pendingEvents.first.retryCount, equals(1));
      expect(syncService.pendingEvents.first.lastError, contains('Execution returned false'));
    });

    test('4. Duplicate level completion (alreadyRewarded: true) acknowledges and removes event safely', () async {
      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({
            'result': {
              'success': true,
              'alreadyRewarded': true,
              'message': 'Level already rewarded previously.',
            }
          }),
          200,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_lvl_duplicate',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 1, 'movesUsed': 8, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(1));
      expect(syncService.pendingCount, equals(0));
    });

    test('5. Duplicate daily reward (ALREADY_EXISTS error status) acknowledges and removes event safely', () async {
      final todayKolkata = getAsiaKolkataDateString();

      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({
            'error': {
              'status': 'ALREADY_EXISTS',
              'message': 'Daily reward for $todayKolkata has already been claimed.',
            }
          }),
          400,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_daily_duplicate',
        uid: 'test_user_uid_101',
        type: SyncEventType.dailyReward,
        payload: {'calendarDate': todayKolkata},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(1));
      expect(syncService.pendingCount, equals(0));
    });

    test('6. Concurrent queue processing is prevented (isProcessing mutex)', () async {
      final inFlightCompleter = Completer<CallableHttpResponse>();

      mockTransport.onPost = (uri, headers, body) async {
        return inFlightCompleter.future;
      };

      final event = PendingSyncEvent(
        eventId: 'evt_mutex_test',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 10, 'movesUsed': 20, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);

      final job1 = syncService.processQueue(force: true);
      expect(syncService.isProcessing, isTrue);

      final job2Result = await syncService.processQueue(force: true);
      expect(job2Result, equals(0));

      inFlightCompleter.complete(
        CallableHttpResponse(jsonEncode({'result': {'success': true}}), 200),
      );

      final job1Result = await job1;
      expect(job1Result, equals(1));
      expect(syncService.isProcessing, isFalse);
      expect(syncService.pendingCount, equals(0));
    });

    test('7. Historical migration is safely gated when isHistoricalMigrationEnabled == false', () async {
      CloudFunctionsService.isHistoricalMigrationEnabled = false;

      final event = PendingSyncEvent(
        eventId: 'evt_unverified_hist',
        uid: 'test_user_uid_101',
        type: SyncEventType.historicalMigration,
        payload: {
          'rewardedLevelIds': [1, 2, 3, 50, 100],
        },
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      final processed = await syncService.processQueue(force: true);

      expect(mockTransport.recordedCalls.isEmpty, isTrue);
      expect(processed, equals(1));
      expect(syncService.pendingCount, equals(0));
    });

    test('8. Max retries boundary: event retired after 5 failures to dead-letter list', () async {
      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({
            'error': {
              'status': 'INTERNAL',
              'message': 'Persistent database crash',
            }
          }),
          500,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_max_retry_test',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 99, 'movesUsed': 50, 'stars': 1},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      for (int i = 1; i <= 4; i++) {
        await syncService.processQueue(force: true);
        expect(syncService.pendingCount, equals(1));
        expect(syncService.pendingEvents.first.retryCount, equals(i));
      }

      await syncService.processQueue(force: true);

      expect(syncService.pendingCount, equals(0));
      expect(syncService.failedEvents.length, equals(1));
      expect(syncService.failedEvents.first.eventId, equals('evt_max_retry_test'));
      expect(syncService.failedEvents.first.retryCount, equals(5));
      expect(syncService.failedEvents.first.lastError, contains('Max retries exceeded'));
    });

    test('9. AUTH GUARD: Unauthenticated queue does not increment retries and aborts early', () async {
      authService.setMockIsAuthenticatedForTesting(false);

      final event = PendingSyncEvent(
        eventId: 'evt_unauth_guard',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 12, 'movesUsed': 10, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      expect(syncService.pendingCount, equals(1));

      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(0));
      expect(syncService.pendingCount, equals(1));
      expect(syncService.pendingEvents.first.retryCount, equals(0), reason: 'Unauthenticated run must NOT increment retry count');
      expect(mockTransport.recordedCalls.isEmpty, isTrue);
    });

    test('10. UID ISOLATION: Player A events never execute under Player B and remain safely retained', () async {
      final eventPlayerA = PendingSyncEvent(
        eventId: 'evt_player_A',
        uid: 'uid_player_A',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 3, 'movesUsed': 9, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(eventPlayerA);

      // Active player is Player B
      authService.setMockUidForTesting('uid_player_B');
      authService.setMockIsAuthenticatedForTesting(true);

      final processedB = await syncService.processQueue(force: true);

      expect(processedB, equals(0));
      expect(syncService.pendingCount, equals(1));
      expect(syncService.pendingEvents.first.retryCount, equals(0));
      expect(mockTransport.recordedCalls.isEmpty, isTrue, reason: 'Player A event must never send under Player B token');

      // Switch active player back to Player A
      authService.setMockUidForTesting('uid_player_A');

      final processedA = await syncService.processQueue(force: true);

      expect(processedA, equals(1));
      expect(syncService.pendingCount, equals(0));
      expect(mockTransport.recordedCalls.length, equals(1));
    });

    test('11. EXPIRED TOKEN RECOVERY: HTTP 401 triggers token refresh and successful retry', () async {
      int postCount = 0;
      bool tokenRefreshed = false;

      authService.setMockTokenProviderForTesting((forceRefresh) {
        if (forceRefresh) {
          tokenRefreshed = true;
          return 'new_refreshed_token_202';
        }
        return 'expired_token_101';
      });

      mockTransport.onPost = (uri, headers, body) async {
        postCount++;
        if (postCount == 1) {
          expect(headers['Authorization'], equals('Bearer expired_token_101'));
          return CallableHttpResponse(
            jsonEncode({
              'error': {
                'status': 'UNAUTHENTICATED',
                'message': 'Player must be authenticated.',
              }
            }),
            401,
          );
        }

        expect(headers['Authorization'], equals('Bearer new_refreshed_token_202'));
        return CallableHttpResponse(
          jsonEncode({
            'result': {
              'success': true,
              'lifetimeCoins': 100,
            }
          }),
          200,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_token_refresh',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 4, 'movesUsed': 7, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      final processed = await syncService.processQueue(force: true);

      expect(tokenRefreshed, isTrue);
      expect(postCount, equals(2));
      expect(processed, equals(1));
      expect(syncService.pendingCount, equals(0));
    });

    test('12. SUCCESS VALIDATION: HTTP 200 with success:false retains event and does not acknowledge', () async {
      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({
            'result': {
              'success': false,
              'message': 'Move validation failed on server',
            }
          }),
          200,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_false_success',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 14, 'movesUsed': 25, 'stars': 1},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(0));
      expect(syncService.pendingCount, equals(1), reason: 'success: false must NOT remove event');
      expect(syncService.pendingEvents.first.retryCount, equals(1));
      expect(syncService.pendingEvents.first.lastError, contains('Execution returned false'));
    });

    test('13. DEAD-LETTER PERSISTENCE: Failed events survive simulated app restart', () async {
      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({'error': {'status': 'INTERNAL', 'message': 'Fail'}}),
          500,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_dead_letter_persist',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 20, 'movesUsed': 10, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);

      // Force 5 failures
      for (int i = 0; i < 5; i++) {
        await syncService.processQueue(force: true);
      }

      expect(syncService.pendingCount, equals(0));
      expect(syncService.failedEvents.length, equals(1));
      expect(syncService.failedEvents.first.eventId, equals('evt_dead_letter_persist'));

      // Simulate app restart: clear in-memory state
      syncService.clearForTesting();
      expect(syncService.pendingCount, equals(0));
      expect(syncService.failedEvents.length, equals(0));

      // Re-initialize from storage adapter
      await syncService.initialize();

      expect(syncService.failedEvents.length, equals(1));
      expect(syncService.failedEvents.first.eventId, equals('evt_dead_letter_persist'));
      expect(syncService.failedEvents.first.retryCount, equals(5));
      expect(syncService.failedEvents.first.lastError, contains('Max retries exceeded'));
    });

    test('14. DEAD-LETTER RECOVERY: retryFailedEvents() restores events with reset retries and original IDs', () async {
      mockTransport.onPost = (uri, headers, body) async {
        return CallableHttpResponse(
          jsonEncode({'error': {'status': 'INTERNAL', 'message': 'Fail'}}),
          500,
        );
      };

      final event = PendingSyncEvent(
        eventId: 'evt_recover_test',
        uid: 'test_user_uid_101',
        type: SyncEventType.levelCompletion,
        payload: {'levelId': 25, 'movesUsed': 15, 'stars': 3},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(event);
      for (int i = 0; i < 5; i++) {
        await syncService.processQueue(force: true);
      }

      expect(syncService.pendingCount, equals(0));
      expect(syncService.failedEvents.length, equals(1));

      // Trigger recovery without immediate auto-sync
      final restoredCount = await syncService.retryFailedEvents(processImmediately: false);

      expect(restoredCount, equals(1));
      expect(syncService.failedEvents.length, equals(0));
      expect(syncService.pendingCount, equals(1));
      expect(syncService.pendingEvents.first.eventId, equals('evt_recover_test'));
      expect(syncService.pendingEvents.first.retryCount, equals(0), reason: 'Recovered event must reset retryCount to 0');
      expect(syncService.pendingEvents.first.payload['levelId'], equals(25));

      // Now server is healthy: processing succeeds
      mockTransport.onPost = null; // returns 200 success
      final processed = await syncService.processQueue(force: true);

      expect(processed, equals(1));
      expect(syncService.pendingCount, equals(0));
    });

    test('15. DAILY REWARD SEMANTICS: Expired past-day offline reward is safely discarded without consuming today\'s reward', () async {
      int dailyRewardCallCount = 0;
      mockTransport.onPost = (uri, headers, body) async {
        if (uri.path.contains('/claimDailyReward')) {
          dailyRewardCallCount++;
        }
        return CallableHttpResponse(jsonEncode({'result': {'success': true}}), 200);
      };

      // Past date (e.g. 2026-01-01)
      final pastDateEvent = PendingSyncEvent(
        eventId: 'daily_2026-01-01_test_user_uid_101',
        uid: 'test_user_uid_101',
        type: SyncEventType.dailyReward,
        payload: {'calendarDate': '2026-01-01'},
        createdAt: DateTime(2026, 1, 1),
      );

      await syncService.enqueue(pastDateEvent);
      final processedPast = await syncService.processQueue(force: true);

      // Must be safely cleared without making an HTTP call
      expect(dailyRewardCallCount, equals(0));
      expect(processedPast, equals(1));
      expect(syncService.pendingCount, equals(0));

      // Now enqueue a reward for TODAY in Asia/Kolkata
      final todayKolkata = getAsiaKolkataDateString();
      final todayEvent = PendingSyncEvent(
        eventId: 'daily_${todayKolkata}_test_user_uid_101',
        uid: 'test_user_uid_101',
        type: SyncEventType.dailyReward,
        payload: {'calendarDate': todayKolkata},
        createdAt: DateTime.now(),
      );

      await syncService.enqueue(todayEvent);
      final processedToday = await syncService.processQueue(force: true);

      // Today's reward IS sent to the server
      expect(dailyRewardCallCount, equals(1));
      expect(processedToday, equals(1));
      expect(syncService.pendingCount, equals(0));
    });
  });
}
