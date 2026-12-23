import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:water_sort_game/config/release_config.dart';
import 'package:water_sort_game/main.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/rewarded_ad_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';
import 'package:water_sort_game/widgets/hint_options_dialog.dart';

ThemeData _testTheme() => ThemeData(splashFactory: InkSplash.splashFactory);

Future<void> _pumpTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InMemoryStorageAdapter storage;

  setUp(() async {
    storage = InMemoryStorageAdapter();
    final gs = GameService.instance;
    gs.disableMidnightTimerForTesting();
    gs.setStorageAdapterForTesting(storage);
    OfflineSyncService.instance.setStorageForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.setStorageForTesting(InMemoryStorageAdapter());
    AuthService.instance.clearForTesting();
    await gs.reloadForTesting();
    gs.resetProgress(defaultCoins: 100);
    RewardedAdService.instance.resetProviderForTesting();
  });

  tearDown(() {
    RewardedAdService.instance.resetProviderForTesting();
    GameService.instance.cancelMidnightTimerForTesting();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
  });

  group('Offline V1 hint economy unit tests', () {
    test('allows 1 free hint per level at 0 coins and keeps 25-coin hints', () async {
      expect(ReleaseConfig.enableAds, isFalse);
      expect(GameService.maxOfflineFreeHintsPerLevel, 1);
      expect(GameService.hintCoinCost, 25);

      final gs = GameService.instance;
      gs.setCoinsForTesting(60);
      gs.beginLevelSession(1);

      expect(gs.freeHintsUsedForLevel(1), 0);
      expect(gs.remainingFreeHintsForLevel(1), 1);
      expect(gs.canUseFreeHint(1), isTrue);

      // 1st free hint succeeds without spending coins
      expect(await gs.claimFreeHint(1), isTrue);
      expect(gs.coins, 60);
      expect(gs.freeHintsUsedForLevel(1), 1);
      expect(gs.remainingFreeHintsForLevel(1), 0);
      expect(gs.canUseFreeHint(1), isFalse);

      // 2nd free hint on same level is rejected
      expect(await gs.claimFreeHint(1), isFalse);
      expect(gs.freeHintsUsedForLevel(1), 1);
      expect(gs.coins, 60);

      // 25-coin hint remains available after free hint is consumed
      expect(await gs.purchaseHint(), isTrue);
      expect(gs.coins, 35);
      expect(await gs.purchaseHint(), isTrue);
      expect(gs.coins, 10);

      // Insufficient coins rejects coin hint cleanly
      expect(await gs.purchaseHint(), isFalse);
      expect(gs.coins, 10);
    });

    test(
      'free hint allowance persists across reload/reopen of same level and resets on new level',
      () async {
        final gs = GameService.instance;
        gs.beginLevelSession(4);

        expect(await gs.claimFreeHint(4), isTrue);
        expect(gs.remainingFreeHintsForLevel(4), 0);

        // Re-entering the same level session preserves used allowance
        gs.beginLevelSession(4);
        expect(gs.freeHintsUsedForLevel(4), 1);
        expect(gs.remainingFreeHintsForLevel(4), 0);

        // App restart / storage reload on the same level preserves allowance
        await gs.reloadForTesting();
        gs.beginLevelSession(4);
        expect(gs.freeHintsUsedForLevel(4), 1);
        expect(gs.remainingFreeHintsForLevel(4), 0);
        expect(gs.canUseFreeHint(4), isFalse);

        // Starting a genuinely new level resets allowance back to 1
        gs.beginLevelSession(5);
        expect(gs.freeHintsUsedForLevel(5), 0);
        expect(gs.remainingFreeHintsForLevel(5), 1);
        expect(gs.canUseFreeHint(5), isTrue);
      },
    );

    test('rewarded ad hint stays unavailable when ads are disabled', () async {
      final gs = GameService.instance;
      gs.setCoinsForTesting(0);
      gs.beginLevelSession(2);

      expect(
        await gs.claimHintWithAd(2),
        equals(RewardedAdResult.unavailable),
      );
      expect(gs.coins, 0);
      expect(gs.remainingFreeHintsForLevel(2), 1);
    });
  });

  group('HintOptionsDialog & WaterSortScreen offline integration tests', () {
    Widget wrapGame({int initialLevel = 1}) {
      return MaterialApp(
        theme: _testTheme(),
        home: WaterSortScreen(initialLevel: initialLevel),
      );
    }

    testWidgets('coin hint deducts 25 coins and highlights a valid pour move',
        (tester) async {
      final gs = GameService.instance;
      gs.setCoinsForTesting(75);

      await tester.pumpWidget(wrapGame(initialLevel: 1));
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaterSortScreen));
      state.setTubesForTest(<List<int>>[
        [0, 1, 0, 1],
        [1, 0, 1, 0],
        <int>[],
      ]);
      await tester.pump();

      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);

      expect(find.byType(HintOptionsDialog), findsOneWidget);
      expect(find.text('Use Hint (25 Coins)'), findsOneWidget);
      expect(find.text('Free Hint (1 left)'), findsOneWidget);
      expect(find.byKey(const ValueKey('hint_option_watch_ad')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('hint_option_coins')));
      await _pumpTransition(tester);

      expect(find.byType(HintOptionsDialog), findsNothing);
      expect(gs.coins, 50);
      expect(gs.remainingFreeHintsForLevel(1), 1);
      expect(state.selectedTube, isNotNull);
      expect(state.hintTarget, isNotNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'grants 1 free hint per level then shows limit notice and keeps 25-coin hints',
        (tester) async {
      final gs = GameService.instance;
      gs.setCoinsForTesting(100);

      await tester.pumpWidget(wrapGame(initialLevel: 1));
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaterSortScreen));
      state.setTubesForTest(<List<int>>[
        [0, 1, 0, 1],
        [1, 0, 1, 0],
        <int>[],
      ]);
      await tester.pump();

      // 1st hint using Free Hint (1 left)
      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);
      expect(find.text('Free Hint (1 left)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hint_option_free_hint')));
      await _pumpTransition(tester);

      expect(find.byType(HintOptionsDialog), findsNothing);
      expect(gs.coins, 100);
      expect(gs.freeHintsUsedForLevel(1), 1);
      expect(gs.remainingFreeHintsForLevel(1), 0);
      expect(state.selectedTube, isNotNull);
      expect(state.hintTarget, isNotNull);

      // 2nd attempt on same level: free hint hidden, limit notice shown, 25-coin hint remains
      state.setTubesForTest(<List<int>>[
        [0, 1, 0, 1],
        [1, 0, 1, 0],
        <int>[],
      ]);
      await tester.pump();

      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);

      expect(find.byKey(const ValueKey('hint_option_free_hint')), findsNothing);
      expect(find.byKey(const ValueKey('hint_option_watch_ad')), findsNothing);
      expect(find.byKey(const ValueKey('hint_free_limit_notice')), findsOneWidget);
      expect(
        find.text(
          'Free hint used for this level (1/1). Use 25-coin hints for more!',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('hint_option_coins')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hint_option_coins')));
      await _pumpTransition(tester);
      expect(gs.coins, 75);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'restarting, pausing/resuming, or reopening same level preserves limit; new level resets it',
        (tester) async {
      final gs = GameService.instance;
      for (int i = 1; i < 4; i++) {
        gs.completeLevel(i, 10);
      }
      gs.setCoinsForTesting(10);

      await tester.pumpWidget(wrapGame(initialLevel: 2));
      await tester.pump();

      dynamic state = tester.state(find.byType(WaterSortScreen));
      state.setTubesForTest(<List<int>>[
        [0, 1, 0, 1],
        [1, 0, 1, 0],
        <int>[],
      ]);
      await tester.pump();

      // Use free hint on level 2 (with insufficient coins = 10)
      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);
      expect(find.text('Need 25 Coins'), findsOneWidget);
      final InkWell coinButton = tester.widget(
        find.byKey(const ValueKey('hint_option_coins')),
      );
      expect(coinButton.onTap, isNull);

      await tester.tap(find.byKey(const ValueKey('hint_option_free_hint')));
      await _pumpTransition(tester);
      expect(gs.coins, 10);
      expect(gs.remainingFreeHintsForLevel(2), 0);

      // Restart same level
      state.restartLevel();
      await _pumpTransition(tester);
      expect(gs.remainingFreeHintsForLevel(2), 0);

      // App pause and resume on same level
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(gs.remainingFreeHintsForLevel(2), 0);

      // Reopen level 2 in a fresh widget tree
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pumpWidget(wrapGame(initialLevel: 2));
      await _pumpTransition(tester);
      state = tester.state(find.byType(WaterSortScreen));
      state.setTubesForTest(<List<int>>[
        [0, 1, 0, 1],
        [1, 0, 1, 0],
        <int>[],
      ]);
      await tester.pump();

      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);
      expect(find.byKey(const ValueKey('hint_option_free_hint')), findsNothing);
      expect(find.byKey(const ValueKey('hint_free_limit_notice')), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await _pumpTransition(tester);

      // Advance to a genuinely new level (level 3)
      state.loadLevel(3);
      await _pumpTransition(tester);
      expect(gs.remainingFreeHintsForLevel(3), 1);

      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);
      expect(find.text('Free Hint (1 left)'), findsOneWidget);
      expect(find.byKey(const ValueKey('hint_free_limit_notice')), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'timed level pauses while HintOptionsDialog is open and resumes after free hint',
        (tester) async {
      final gs = GameService.instance;
      for (int i = 1; i < 6; i++) {
        gs.completeLevel(i, 10);
      }
      gs.setCoinsForTesting(50);

      // Timed level (level 6+)
      await tester.pumpWidget(wrapGame(initialLevel: 6));
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaterSortScreen));
      state.setTubesForTest(<List<int>>[
        [0, 1, 0, 1],
        [1, 0, 1, 0],
        <int>[],
      ]);
      await tester.pump();

      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);
      final int pausedSeconds = state.remainingSecondsForTest as int;

      // Timer remains paused while dialog is open
      await tester.pump(const Duration(seconds: 2));
      expect(state.remainingSecondsForTest, pausedSeconds);

      await tester.tap(find.byKey(const ValueKey('hint_option_free_hint')));
      await _pumpTransition(tester);

      expect(find.byType(HintOptionsDialog), findsNothing);
      expect(gs.freeHintsUsedForLevel(6), 1);
      expect(gs.remainingFreeHintsForLevel(6), 0);
      expect(gs.coins, 50);
      expect(state.selectedTube, isNotNull);
      expect(state.hintTarget, isNotNull);

      // Timer resumes ticking after dialog closes
      await tester.pump(const Duration(seconds: 2));
      expect(
        state.remainingSecondsForTest as int,
        lessThan(pausedSeconds),
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'does not open dialog or charge coins if no valid hint move exists',
        (tester) async {
      final gs = GameService.instance;
      for (int i = 1; i < 6; i++) {
        gs.completeLevel(i, 10);
      }
      gs.setCoinsForTesting(50);

      await tester.pumpWidget(wrapGame(initialLevel: 1));
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaterSortScreen));
      // Stuck state: full tubes with mixed colors and no empty tube
      state.setTubesForTest([
        [0, 1, 0, 1],
        [1, 0, 1, 0],
      ]);
      await tester.pump();

      await tester.tap(find.text('HINT'));
      await _pumpTransition(tester);

      expect(find.byType(HintOptionsDialog), findsNothing);
      expect(gs.coins, 50);
      expect(gs.freeHintsUsedForLevel(1), 0);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
