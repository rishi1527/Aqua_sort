import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:water_sort_game/config/release_config.dart';
import 'package:water_sort_game/models/pending_sync_event.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/firebase_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/storage_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late IoStorageAdapter gameStorage;
  late IoStorageAdapter syncStorage;
  late IoStorageAdapter authStorage;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('aquasort_phase1_storage_');
    gameStorage = IoStorageAdapter(
      fileName: GameService.storageFileName,
      baseDirectory: tempDir,
    );
    syncStorage = IoStorageAdapter(
      fileName: OfflineSyncService.storageFileName,
      baseDirectory: tempDir,
    );
    authStorage = IoStorageAdapter(
      fileName: AuthService.storageFileName,
      baseDirectory: tempDir,
    );

    FirebaseService.setInitializedForTesting(false);
    ReleaseConfig.setOnlineSyncOverrideForTesting(null);
    GameService.instance.disableMidnightTimerForTesting();
    GameService.instance.setStorageAdapterForTesting(gameStorage);
    OfflineSyncService.instance.setStorageForTesting(
      syncStorage,
      legacyStorage: gameStorage,
    );
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.setStorageForTesting(authStorage);
    AuthService.instance.clearForTesting();
    GameService.instance.resetProgress(defaultCoins: 0);
  });

  tearDown(() async {
    ReleaseConfig.setOnlineSyncOverrideForTesting(null);
    GameService.instance.cancelMidnightTimerForTesting();
    await gameStorage.load();
    await syncStorage.load();
    await authStorage.load();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('each service defaults to its own dedicated storage file name', () {
    expect(GameService.storageFileName, 'aquasort_savedata.json');
    expect(OfflineSyncService.storageFileName, 'aquasort_sync_queue.json');
    expect(AuthService.storageFileName, 'aquasort_auth.json');

    final defaultGame = getStorageAdapter() as IoStorageAdapter;
    final defaultSync =
        getStorageAdapter(fileName: OfflineSyncService.storageFileName)
            as IoStorageAdapter;
    final defaultAuth =
        getStorageAdapter(fileName: AuthService.storageFileName)
            as IoStorageAdapter;

    expect(defaultGame.fileName, 'aquasort_savedata.json');
    expect(defaultSync.fileName, 'aquasort_sync_queue.json');
    expect(defaultAuth.fileName, 'aquasort_auth.json');
  });

  test(
    'saving sync queue cannot erase player data, and saving player data cannot erase queued events',
    () async {
      ReleaseConfig.setOnlineSyncOverrideForTesting(true);
      await AuthService.instance.initialize();
      final uid = AuthService.instance.currentUid;
      expect(uid, startsWith('player_offline_'));

      // 1. Seed existing player data in GameService and flush to disk
      final gs = GameService.instance;
      gs.resetProgress(defaultCoins: 500);
      gs.unlockThemeForTesting('ocean_valley');
      gs.unlockBottleForTesting('wave_bottle');
      gs.selectTheme('ocean_valley');
      gs.selectBottle('wave_bottle');
      gs.saveBestStars(1, 3);
      gs.completeLevel(1, 8, earnedStars: 3); // +50 coins, enqueues sync event
      await gs.claimDailyReward(); // +30 coins, enqueues daily event

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(gs.coins, 580);
      expect(gs.lifetimeEarnedCoins, 580);
      expect(gs.currentLevel, 2);
      expect(gs.isThemeOwned('ocean_valley'), isTrue);
      expect(gs.isBottleOwned('wave_bottle'), isTrue);
      expect(OfflineSyncService.instance.pendingCount, 2);

      // 2. Also mutate sync queue independently (markFailed + enqueue + retry)
      final extraEvent = PendingSyncEvent(
        eventId: 'manual_evt_$uid',
        uid: uid,
        type: SyncEventType.levelCompletion,
        payload: const {'levelId': 2, 'movesUsed': 10, 'stars': 3},
        createdAt: DateTime.now(),
      );
      await OfflineSyncService.instance.enqueue(extraEvent);
      await OfflineSyncService.instance.markFailed(
        extraEvent.eventId,
        'Offline test failure',
      );

      expect(OfflineSyncService.instance.pendingCount, 3);
      expect(OfflineSyncService.instance.failedEvents.length, 1);

      // 3. Verify all 3 files exist separately on disk and hold only their own domain keys
      expect(gameStorage.file.existsSync(), isTrue);
      expect(syncStorage.file.existsSync(), isTrue);
      expect(authStorage.file.existsSync(), isTrue);

      final savedGameJson =
          jsonDecode(await gameStorage.load() ?? '') as Map<String, dynamic>;
      final savedSyncJson =
          jsonDecode(await syncStorage.load() ?? '') as Map<String, dynamic>;
      final savedAuthJson =
          jsonDecode(await authStorage.load() ?? '') as Map<String, dynamic>;

      expect(savedGameJson['coins'], 580);
      expect(savedGameJson.containsKey('pendingEvents'), isFalse);
      expect(savedGameJson.containsKey('failedEvents'), isFalse);
      expect(savedGameJson.containsKey('cachedUid'), isFalse);

      expect((savedSyncJson['pendingEvents'] as List).length, 3);
      expect((savedSyncJson['failedEvents'] as List).length, 1);
      expect(savedSyncJson.containsKey('coins'), isFalse);
      expect(savedSyncJson.containsKey('currentLevel'), isFalse);

      expect(savedAuthJson['cachedUid'], uid);
      expect(savedAuthJson.containsKey('coins'), isFalse);
      expect(savedAuthJson.containsKey('pendingEvents'), isFalse);

      // 4. Now perform further GameService writes and verify queue is STILL intact on disk
      await gs.purchaseHint(); // -25 coins -> 555
      await gs.reloadForTesting();

      OfflineSyncService.instance.clearForTesting();
      await OfflineSyncService.instance.initialize();

      expect(gs.coins, 555);
      expect(gs.lifetimeEarnedCoins, 580);
      expect(gs.currentLevel, 2);
      expect(gs.getStarsForLevel(1), 3);
      expect(gs.isThemeOwned('ocean_valley'), isTrue);
      expect(gs.isBottleOwned('wave_bottle'), isTrue);
      expect(OfflineSyncService.instance.pendingCount, 3);
      expect(OfflineSyncService.instance.failedEvents.length, 1);
      expect(
        OfflineSyncService.instance.failedEvents.first.eventId,
        'manual_evt_$uid',
      );
    },
  );

  test(
    'offline startup and cold restart preserve the exact same UID in aquasort_auth.json without touching savedata',
    () async {
      // Seed custom player save first
      await gameStorage.save(
        jsonEncode({
          'currentLevel': 7,
          'completedLevels': [1, 2, 3, 4, 5, 6],
          'rewardedLevelIds': [1, 2, 3, 4, 5, 6],
          'coins': 300,
          'lifetimeEarnedCoins': 300,
          'economyV2MigrationDone': true,
        }),
      );
      final beforeSaveRaw = await gameStorage.load();

      // Launch 1 offline
      await AuthService.instance.initialize();
      final firstUid = AuthService.instance.currentUid;
      expect(firstUid, startsWith('player_offline_'));
      expect(authStorage.file.existsSync(), isTrue);

      // Launch 2 offline (simulated cold restart)
      await AuthService.instance.reloadForTesting();
      final secondUid = AuthService.instance.currentUid;
      expect(secondUid, equals(firstUid));

      // Verify previously persisted Firebase UID also survives offline restart
      await authStorage.save(
        jsonEncode({
          'cachedUid': 'firebase_uid_persisted_999',
          'offlineFallbackUid': firstUid,
        }),
      );
      await AuthService.instance.reloadForTesting();
      expect(AuthService.instance.currentUid, 'firebase_uid_persisted_999');

      // Savedata untouched by AuthService initialization and restarts
      expect(await gameStorage.load(), equals(beforeSaveRaw));
      expect(syncStorage.file.existsSync(), isFalse);
    },
  );

  test(
    'safely migrates legacy pending and failed events out of aquasort_savedata.json without losing player progress',
    () async {
      ReleaseConfig.setOnlineSyncOverrideForTesting(true);
      final legacyPending = PendingSyncEvent(
        eventId: 'level_4_legacy_uid',
        uid: 'legacy_uid',
        type: SyncEventType.levelCompletion,
        payload: const {'levelId': 4, 'movesUsed': 9, 'stars': 3},
        createdAt: DateTime(2026, 12, 1),
      );
      final legacyFailed = PendingSyncEvent(
        eventId: 'daily_2026-12-01_legacy_uid',
        uid: 'legacy_uid',
        type: SyncEventType.dailyReward,
        payload: const {'calendarDate': '2026-12-01'},
        createdAt: DateTime(2026, 12, 1),
        retryCount: 5,
        lastError: 'HTTP 503',
      );

      await gameStorage.save(
        jsonEncode({
          'currentLevel': 5,
          'completedLevels': [1, 2, 3, 4],
          'rewardedLevelIds': [1, 2, 3, 4],
          'starsPerLevel': {'1': 3, '2': 2, '3': 3, '4': 3},
          'coins': 420,
          'lifetimeEarnedCoins': 620,
          'economyV2MigrationDone': true,
          'unlockedThemeIds': ['simple', 'cherry_blossom'],
          'unlockedBottleIds': ['classic_tube', 'classic_flask', 'heart_bottle'],
          'pendingEvents': [legacyPending.toJson()],
          'failedEvents': [legacyFailed.toJson()],
        }),
      );

      // Simulate startup where GameService loads first
      await GameService.instance.reloadForTesting();
      await OfflineSyncService.instance.initialize();

      // Queue events preserved in aquasort_sync_queue.json
      expect(syncStorage.file.existsSync(), isTrue);
      expect(OfflineSyncService.instance.pendingCount, 1);
      expect(
        OfflineSyncService.instance.pendingEvents.first.eventId,
        'level_4_legacy_uid',
      );
      expect(OfflineSyncService.instance.failedEvents.length, 1);
      expect(
        OfflineSyncService.instance.failedEvents.first.eventId,
        'daily_2026-12-01_legacy_uid',
      );

      // All player progress, coins, stars, and unlocks preserved in GameService
      final gs = GameService.instance;
      expect(gs.currentLevel, 5);
      expect(gs.completedLevels, containsAll([1, 2, 3, 4]));
      expect(gs.coins, 420);
      expect(gs.lifetimeEarnedCoins, 620);
      expect(gs.getStarsForLevel(2), 2);
      expect(gs.isThemeOwned('cherry_blossom'), isTrue);
      expect(gs.isBottleOwned('heart_bottle'), isTrue);
    },
  );

  test(
    'rapid concurrent saves do not corrupt JSON files on disk',
    () async {
      await AuthService.instance.initialize();
      final uid = AuthService.instance.currentUid;
      final gs = GameService.instance;

      for (int i = 1; i <= 10; i++) {
        gs.completeLevel(i, 5, earnedStars: 3);
        gs.setSound(i.isEven);
        await OfflineSyncService.instance.enqueue(
          PendingSyncEvent(
            eventId: 'concurrent_evt_${i}_$uid',
            uid: uid,
            type: SyncEventType.levelCompletion,
            payload: {'levelId': i, 'movesUsed': 5, 'stars': 3},
            createdAt: DateTime.now(),
          ),
        );
      }

      final gameRaw = await gameStorage.load();
      final syncRaw = await syncStorage.load();
      final authRaw = await authStorage.load();

      final gameJson = jsonDecode(gameRaw!) as Map<String, dynamic>;
      final syncJson = jsonDecode(syncRaw!) as Map<String, dynamic>;
      final authJson = jsonDecode(authRaw!) as Map<String, dynamic>;

      expect(gameJson['coins'], 500);
      expect((gameJson['completedLevels'] as List).length, 10);
      expect((syncJson['pendingEvents'] as List).length, greaterThanOrEqualTo(10));
      expect(authJson['cachedUid'], uid);
    },
  );
}
