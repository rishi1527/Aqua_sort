import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:water_sort_game/config/release_config.dart';
import 'package:water_sort_game/main.dart';
import 'package:water_sort_game/screens/bottles_screen.dart';
import 'package:water_sort_game/screens/themes_screen.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/rewarded_ad_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';
import 'package:water_sort_game/widgets/timeout_dialog.dart';

class _FakeLoadedRewardedAd implements LoadedRewardedAdHandle {
  @override
  Future<void> show({
    required VoidCallback onUserEarnedReward,
    required VoidCallback onAdShowed,
    required VoidCallback onAdDismissed,
    required void Function(String errorMessage) onAdFailedToShow,
  }) async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GameService.instance.setStorageAdapterForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.setStorageForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.setStorageForTesting(InMemoryStorageAdapter());
    AuthService.instance.clearForTesting();
    GameService.instance.disableMidnightTimerForTesting();
    GameService.instance.resetProgress();
    RewardedAdService.instance.resetProviderForTesting();
  });

  tearDown(() {
    RewardedAdService.instance.resetProviderForTesting();
    GameService.instance.cancelMidnightTimerForTesting();
    GameService.instance.resetProgress();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
  });

  group('AquaSort — Offline Ad-Free Rewarded Safety & Fallback Tests', () {
    test(
      'RewardedAdService disables SDK initialization and ad requests in V1',
      () async {
        expect(ReleaseConfig.enableAds, isFalse);

        final service = RewardedAdService.instance;
        expect(RewardedAdService.disabledAdUnitId, isEmpty);
        expect(service.activeAdUnitId, isEmpty);

        var sdkInitCalls = 0;
        var loadCalls = 0;

        service.configureGoogleAdsForTesting(
          isSupportedPlatform: true,
          sdkInitializer: () async {
            sdkInitCalls++;
          },
          adLoader: ({
            required String adUnitId,
            required void Function(LoadedRewardedAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) {
            loadCalls++;
            onAdLoaded(_FakeLoadedRewardedAd());
          },
        );

        expect(await service.initialize(), isFalse);
        expect(await service.ensureSdkInitialized(), isFalse);
        service.preloadIfNeeded();
        expect(service.isInitialized, isFalse);
        expect(service.isAdAvailable, isFalse);
        expect(sdkInitCalls, equals(0));
        expect(loadCalls, equals(0));

        expect(
          service.activeProviderForTesting,
          isA<PlaceholderRewardedAdProvider>(),
        );
        expect(
          await service.showRewardedAd(),
          equals(RewardedAdResult.unavailable),
        );
        expect(
          await service.showExtraTimeAd(),
          equals(RewardedAdResult.unavailable),
        );
      },
    );

    test(
      'Ad-based unlock and hint entry points stay disabled and grant nothing',
      () async {
        final gs = GameService.instance;
        gs.setCoinsForTesting(100);
        gs.lockThemeForTesting('moonlight_lake');
        gs.lockBottleForTesting('wave_bottle');

        expect(await gs.unlockThemeWithAd('moonlight_lake'), isFalse);
        expect(await gs.unlockBottleSkinWithAd('wave_bottle'), isFalse);
        expect(
          await gs.claimHintWithAd(1),
          equals(RewardedAdResult.unavailable),
        );

        expect(gs.isThemeOwned('moonlight_lake'), isFalse);
        expect(gs.isBottleOwned('wave_bottle'), isFalse);
        expect(gs.coins, equals(100));
      },
    );

    testWidgets(
      'ThemesScreen and BottlesScreen replace ad prompts with coin purchases and milestone badges',
      (tester) async {
        tester.view.physicalSize = const Size(500, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final gameService = GameService.instance;
        gameService.setCoinsForTesting(3200);
        gameService.lockThemeForTesting('moonlight_lake');
        gameService.lockBottleForTesting('conical_flask');

        // 1. ThemesScreen renders BUY WITH COINS and FREE AT LVL badges without ad text
        await tester.pumpWidget(const MaterialApp(home: ThemesScreen()));
        await tester.pump();
        expect(find.text('WATCH AD TO UNLOCK'), findsNothing);
        expect(find.text('Ads unavailable'), findsNothing);
        expect(find.text('BUY WITH COINS (1700)'), findsOneWidget);
        expect(find.text('FREE AT LVL 5'), findsOneWidget);

        await tester.tap(find.text('BUY WITH COINS (1700)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(gameService.isThemeOwned('moonlight_lake'), isTrue);
        expect(gameService.coins, equals(1500));

        // 2. BottlesScreen renders BUY WITH COINS and FREE AT LVL badges without ad text
        await tester.pumpWidget(const MaterialApp(home: BottlesScreen()));
        await tester.pump();
        expect(find.text('WATCH AD TO UNLOCK'), findsNothing);
        expect(find.text('Ads unavailable'), findsNothing);
        expect(find.text('BUY WITH COINS (1500)'), findsOneWidget);
        expect(find.text('FREE AT LVL 4'), findsOneWidget);

        await tester.tap(find.text('BUY WITH COINS (1500)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(gameService.isBottleOwned('conical_flask'), isTrue);
        expect(gameService.coins, equals(0));
      },
    );

    testWidgets(
      'TimeoutDialog uses offline 25-coin +60s extra time and stays usable with 0 coins',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        for (int i = 1; i < 4; i++) {
          GameService.instance.completeLevel(i, 10);
        }

        // Start with 25 coins so 1 coin-funded extra time claim succeeds
        GameService.instance.setCoinsForTesting(25);

        await tester.pumpWidget(
          const MaterialApp(home: WaterSortScreen(initialLevel: 4)),
        );
        await tester.pump();

        // Advance 30s -> TimeoutDialog appears
        await tester.pump(const Duration(seconds: 30));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(TimeoutDialog), findsOneWidget);

        await tester.tap(find.text('+60s Extra Time (25 Coins) (0/2)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(TimeoutDialog), findsNothing);
        expect(GameService.instance.coins, equals(0));
        expect(find.text('01:00'), findsOneWidget);

        // Advance 60s -> TimeoutDialog appears with 0 coins remaining
        await tester.pump(const Duration(seconds: 60));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(TimeoutDialog), findsOneWidget);
        expect(find.text('Need 25 Coins (+60s) (1/2)'), findsOneWidget);

        // Offline Retry Level still resets timer cleanly
        await tester.tap(find.text('Retry Level'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(TimeoutDialog), findsNothing);
        expect(find.text('00:30'), findsOneWidget);
      },
    );
  });
}
