import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:water_sort_game/models/leaderboard_entry.dart';
import 'package:water_sort_game/screens/home_screen.dart';
import 'package:water_sort_game/screens/leaderboard_screen.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/firebase_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/leaderboard_service.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LeaderboardScreen.enableAnimations = false;
    FirebaseService.setInitializedForTesting(false);
    GameService.instance.setStorageAdapterForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.setStorageForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.setStorageForTesting(InMemoryStorageAdapter());
    AuthService.instance.clearForTesting();
    GameService.instance.disableMidnightTimerForTesting();
    GameService.instance.resetProgress();
    LeaderboardService.instance.setStatusForTesting(LeaderboardStatus.offline);
  });

  tearDown(() {
    GameService.instance.cancelMidnightTimerForTesting();
    GameService.instance.resetProgress();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
  });

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  ScrollController mapScrollController(WidgetTester tester) {
    final finder = find.byKey(const PageStorageKey<String>('journey_map_scroll'));
    expect(finder, findsOneWidget);
    final scrollView = tester.widget<SingleChildScrollView>(finder);
    expect(scrollView.controller, isNotNull);
    return scrollView.controller!;
  }

  group('HomeScreen Map Scroll Restoration Regression Tests', () {
    testWidgets(
      'preserves exact Map scroll offset when navigating Map -> Shop/Themes -> Map',
      (WidgetTester tester) async {
        await pumpHome(tester);

        final controller = mapScrollController(tester);
        final double savedOffset =
            (controller.position.maxScrollExtent * 0.45).roundToDouble();
        controller.jumpTo(savedOffset);
        await tester.pump();
        expect(controller.offset, closeTo(savedOffset, 0.5));
        expect(savedOffset, greaterThan(100.0));

        // Navigate Map -> Shop
        await tester.tap(find.text('Shop'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 350));

        // Switch to Themes sub-tab inside Shop
        final themesTab = find.text('Themes (20)');
        expect(themesTab, findsOneWidget);
        await tester.tap(themesTab);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const ValueKey('shop_themes_grid')), findsOneWidget);

        // Trigger a theme notification while on Themes tab
        GameService.instance.selectTheme('deep_ocean');
        await tester.pump(const Duration(milliseconds: 100));

        // Return Themes/Shop -> Map
        await tester.tap(find.text('Map'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 700));

        final restoredController = mapScrollController(tester);
        expect(identical(restoredController, controller), isTrue);
        expect(restoredController.offset, closeTo(savedOffset, 0.5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'preserves exact Map scroll offset when navigating Map -> Leaderboard -> Map',
      (WidgetTester tester) async {
        await pumpHome(tester);

        final controller = mapScrollController(tester);
        final double savedOffset =
            (controller.position.maxScrollExtent * 0.52).roundToDouble();
        controller.jumpTo(savedOffset);
        await tester.pump();
        expect(controller.offset, closeTo(savedOffset, 0.5));
        expect(savedOffset, greaterThan(100.0));

        // Navigate Map -> Leaderboard
        await tester.tap(find.text('Leaderboard'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 350));

        // Return Leaderboard -> Map
        await tester.tap(find.text('Map'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 700));

        final restoredController = mapScrollController(tester);
        expect(identical(restoredController, controller), isTrue);
        expect(restoredController.offset, closeTo(savedOffset, 0.5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'does not auto-scroll on unrelated GameService notifications, but auto-scrolls on level progression',
      (WidgetTester tester) async {
        await pumpHome(tester);

        final controller = mapScrollController(tester);
        final double manualOffset =
            (controller.position.maxScrollExtent * 0.35).roundToDouble();
        controller.jumpTo(manualOffset);
        await tester.pump();
        expect(controller.offset, closeTo(manualOffset, 0.5));

        // Unrelated GameService updates must not disturb manual Map scroll position
        GameService.instance.addCoins(25);
        GameService.instance.selectTheme('deep_ocean');
        GameService.instance.setHaptics(false);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 700));

        expect(controller.offset, closeTo(manualOffset, 0.5));

        // Genuine level progression should auto-scroll to the newly unlocked level
        GameService.instance.completeLevel(1, 5);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 700));

        expect(controller.offset, isNot(closeTo(manualOffset, 10.0)));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
