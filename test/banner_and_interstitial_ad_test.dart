import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:water_sort_game/config/release_config.dart';
import 'package:water_sort_game/main.dart';
import 'package:water_sort_game/screens/bottles_screen.dart';
import 'package:water_sort_game/screens/home_screen.dart';
import 'package:water_sort_game/screens/journey_screen.dart';
import 'package:water_sort_game/screens/leaderboard_screen.dart';
import 'package:water_sort_game/screens/stats_screen.dart';
import 'package:water_sort_game/screens/themes_screen.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/banner_ad_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/interstitial_ad_service.dart';
import 'package:water_sort_game/services/mock_leaderboard_provider.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/rewarded_ad_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';
import 'package:water_sort_game/widgets/adaptive_banner_ad.dart';
import 'package:water_sort_game/widgets/timeout_dialog.dart';

class _FakeLoadedBannerAd implements LoadedBannerAdHandle {
  _FakeLoadedBannerAd({
    required this.width,
    required this.height,
  });

  @override
  final double width;

  @override
  final double height;

  @override
  Widget buildWidget(BuildContext context) {
    return Container(
      key: ValueKey('fake_banner_${width.toInt()}x${height.toInt()}'),
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeLoadedInterstitialAd implements LoadedInterstitialAdHandle {
  @override
  Future<void> show({
    required VoidCallback onAdShowed,
    required VoidCallback onAdDismissed,
    required void Function(String errorMessage) onAdFailedToShow,
  }) async {}

  @override
  Future<void> dispose() async {}
}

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

ThemeData _testTheme() {
  return ThemeData(splashFactory: InkSplash.splashFactory);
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
    InterstitialAdService.instance.resetProviderForTesting();
    BannerAdService.instance.resetForTesting();
    LeaderboardScreen.enableAnimations = false;
  });

  tearDown(() {
    LeaderboardScreen.enableAnimations = true;
    RewardedAdService.instance.resetProviderForTesting();
    InterstitialAdService.instance.resetProviderForTesting();
    BannerAdService.instance.resetForTesting();
    GameService.instance.cancelMidnightTimerForTesting();
    GameService.instance.resetProgress();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
  });

  group('Ad-Free V1 SDK & Unit ID Safeguards', () {
    test(
      'ReleaseConfig disables all ads and clears ad unit IDs across every service',
      () async {
        expect(ReleaseConfig.enableAds, isFalse);

        expect(RewardedAdService.disabledAdUnitId, isEmpty);
        expect(BannerAdService.disabledAdUnitId, isEmpty);
        expect(InterstitialAdService.disabledAdUnitId, isEmpty);

        expect(RewardedAdService.instance.activeAdUnitId, isEmpty);
        expect(BannerAdService.instance.activeAdUnitId, isEmpty);
        expect(InterstitialAdService.instance.activeAdUnitId, isEmpty);
        expect(BannerAdService.instance.isEnabled, isFalse);

        int sdkInitCalls = 0;
        int rewardedLoadCalls = 0;
        int interstitialLoadCalls = 0;
        int bannerLoadCalls = 0;

        RewardedAdService.instance.configureGoogleAdsForTesting(
          isSupportedPlatform: true,
          sdkInitializer: () async {
            sdkInitCalls++;
          },
          adLoader: ({
            required String adUnitId,
            required void Function(LoadedRewardedAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) {
            rewardedLoadCalls++;
            onAdLoaded(_FakeLoadedRewardedAd());
          },
        );

        InterstitialAdService.instance.configureGoogleAdsForTesting(
          isSupportedPlatform: true,
          adLoader: ({
            required String adUnitId,
            required void Function(LoadedInterstitialAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) {
            interstitialLoadCalls++;
            onAdLoaded(_FakeLoadedInterstitialAd());
          },
        );

        BannerAdService.instance.configureForTesting(
          isSupportedPlatform: true,
          enabled: true,
          adLoader: ({
            required String adUnitId,
            required AdSize size,
            required void Function(LoadedBannerAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) async {
            bannerLoadCalls++;
            onAdLoaded(
              _FakeLoadedBannerAd(
                width: size.width.toDouble(),
                height: size.height.toDouble(),
              ),
            );
          },
        );

        final results = await Future.wait([
          RewardedAdService.instance.initialize(),
          InterstitialAdService.instance.initialize(),
          RewardedAdService.instance.ensureSdkInitialized(),
        ]);

        expect(results, equals([false, false, false]));
        RewardedAdService.instance.preloadIfNeeded();
        InterstitialAdService.instance.preloadIfNeeded();

        expect(BannerAdService.instance.isEnabled, isFalse);
        await BannerAdService.instance.loadBanner(
          size: AdSize.banner,
          onAdLoaded: (_) {},
          onAdFailedToLoad: (_) {},
        );

        expect(sdkInitCalls, equals(0));
        expect(rewardedLoadCalls, equals(0));
        expect(interstitialLoadCalls, equals(0));
        expect(bannerLoadCalls, equals(0));
        expect(RewardedAdService.instance.isAdAvailable, isFalse);
        expect(InterstitialAdService.instance.isAdAvailable, isFalse);
        expect(
          await InterstitialAdService.instance.showAfterLevelCompletion(
            completionId: 'v1_ad_free_check',
          ),
          equals(InterstitialAdResult.unavailable),
        );
      },
    );
  });

  group('Ad-Free Banner Removal Across Screens', () {
    testWidgets(
      'AdaptiveBannerAd renders zero size and triggers zero banner requests',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        int bannerLoadCalls = 0;
        BannerAdService.instance.configureForTesting(
          isSupportedPlatform: true,
          adLoader: ({
            required String adUnitId,
            required AdSize size,
            required void Function(LoadedBannerAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) async {
            bannerLoadCalls++;
            onAdLoaded(
              _FakeLoadedBannerAd(
                width: size.width.toDouble(),
                height: size.height.toDouble(),
              ),
            );
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: const Scaffold(
              body: Column(
                children: [
                  Expanded(child: SizedBox.shrink()),
                  AdaptiveBannerAd(),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(bannerLoadCalls, equals(0));
        expect(
          find.byKey(const ValueKey('adaptive_banner_ad_container')),
          findsNothing,
        );
        expect(tester.getSize(find.byType(AdaptiveBannerAd)), equals(Size.zero));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Home, Bottles, Themes, Journey, Stats, and Leaderboard render cleanly with zero banners',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        int bannerLoadCalls = 0;
        BannerAdService.instance.configureForTesting(
          isSupportedPlatform: true,
          adLoader: ({
            required String adUnitId,
            required AdSize size,
            required void Function(LoadedBannerAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) async {
            bannerLoadCalls++;
          },
        );

        for (final screen in <Widget>[
          const HomeScreen(),
          const BottlesScreen(),
          const ThemesScreen(),
          const JourneyScreen(),
          const StatsScreen(),
          LeaderboardScreen(
            mockProvider: MockLeaderboardProvider.instance,
            showBackButton: true,
          ),
          LeaderboardScreen(
            mockProvider: MockLeaderboardProvider.instance,
            showBackButton: false,
          ),
        ]) {
          await tester.pumpWidget(
            MaterialApp(theme: _testTheme(), home: screen),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            find.byKey(const ValueKey('adaptive_banner_ad_container')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }

        expect(bannerLoadCalls, equals(0));
      },
    );
  });

  group('Ad-Free Level Completion & Navigation', () {
    testWidgets(
      'WaterSortScreen advances from Level 4 to Level 5 directly without interstitials',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        for (int i = 1; i < 4; i++) {
          GameService.instance.completeLevel(i, 10);
        }
        GameService.instance.setCoinsForTesting(0);

        int interstitialLoads = 0;
        InterstitialAdService.instance.configureGoogleAdsForTesting(
          isSupportedPlatform: true,
          adLoader: ({
            required String adUnitId,
            required void Function(LoadedInterstitialAdHandle ad) onAdLoaded,
            required void Function(String errorMessage) onAdFailedToLoad,
          }) {
            interstitialLoads++;
          },
        );
        await InterstitialAdService.instance.initialize();

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: const WaterSortScreen(initialLevel: 4),
          ),
        );
        await tester.pump();

        // Timeout -> Retry runs offline without ads
        await tester.pump(const Duration(seconds: 30));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(TimeoutDialog), findsOneWidget);
        await tester.tap(find.text('Retry Level'));
        await tester.pump();

        // Complete Level 4 via winning pour
        final dynamic state = tester.state(find.byType(WaterSortScreen));
        state.setTubesForTest([
          [0, 0, 0],
          [0],
          <int>[],
        ]);
        await tester.pump();
        final tubeFinders = find.byType(TubeWidget);
        await tester.tap(tubeFinders.at(1));
        await tester.pump();
        await tester.tap(tubeFinders.at(0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pump(const Duration(milliseconds: 700));

        expect(find.text('LEVEL COMPLETE!'), findsOneWidget);
        expect(GameService.instance.coins, equals(50));

        // Tapping NEXT LEVEL advances directly to Level 5
        await tester.tap(find.text('NEXT LEVEL'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(state.level, equals(5));
        expect(state.won, isFalse);
        expect(GameService.instance.coins, equals(50));
        expect(interstitialLoads, equals(0));
      },
    );

    testWidgets(
      'Level 100 completion pops cleanly back to Map screen without interstitials',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        for (int i = 1; i < 100; i++) {
          GameService.instance.completeLevel(i, 10);
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const WaterSortScreen(initialLevel: 100),
                      ),
                    );
                  },
                  child: const Text('OPEN LEVEL 100'),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tap(find.text('OPEN LEVEL 100'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(WaterSortScreen), findsOneWidget);

        final dynamic state = tester.state(find.byType(WaterSortScreen));
        state.setTubesForTest([
          [0, 0, 0],
          [0],
          <int>[],
        ]);
        await tester.pump();
        await tester.tap(find.byType(TubeWidget).at(1));
        await tester.pump();
        await tester.tap(find.byType(TubeWidget).at(0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pump(const Duration(milliseconds: 700));

        expect(find.text('JOURNEY COMPLETE'), findsOneWidget);
        await tester.tap(find.text('JOURNEY COMPLETE'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(WaterSortScreen), findsNothing);
        expect(find.text('OPEN LEVEL 100'), findsOneWidget);
      },
    );
  });
}
