import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:water_sort_game/models/leaderboard_entry.dart';
import 'package:water_sort_game/screens/home_screen.dart';
import 'package:water_sort_game/screens/leaderboard_screen.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/banner_ad_service.dart';
import 'package:water_sort_game/services/firebase_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/leaderboard_service.dart';
import 'package:water_sort_game/services/mock_leaderboard_provider.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';
import 'package:water_sort_game/widgets/nickname_dialog.dart';

ThemeData _testTheme() => ThemeData(splashFactory: InkSplash.splashFactory);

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
    BannerAdService.instance.resetForTesting();
    LeaderboardService.instance.setStatusForTesting(LeaderboardStatus.offline);
    MockLeaderboardProvider.instance.setStatusForTesting(
      LeaderboardStatus.loaded,
    );
  });

  tearDown(() {
    LeaderboardScreen.enableAnimations = true;
    FirebaseService.setInitializedForTesting(false);
    BannerAdService.instance.resetForTesting();
    GameService.instance.cancelMidnightTimerForTesting();
    GameService.instance.resetProgress();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
    LeaderboardService.instance.setStatusForTesting(LeaderboardStatus.offline);
  });

  group('AquaSort — Leaderboard Coming Soon UI & Navigation Tests', () {
    testWidgets(
      '1. Renders premium Coming Soon card, large trophy visual, and exact copy while removing legacy ranking UI',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: LeaderboardScreen(
              mockProvider: MockLeaderboardProvider.instance,
              showBackButton: false,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Required Coming Soon visual elements & copy
        final trophyFinder = find.byKey(const ValueKey('coming_soon_trophy'));
        final cardFinder = find.byKey(
          const ValueKey('leaderboard_coming_soon_card'),
        );
        expect(trophyFinder, findsOneWidget);
        expect(cardFinder, findsOneWidget);
        expect(find.byType(BackdropFilter), findsOneWidget);

        final trophySize = tester.getSize(trophyFinder);
        expect(trophySize.width, greaterThanOrEqualTo(100));
        expect(trophySize.height, greaterThanOrEqualTo(100));

        expect(find.text('Coming Soon'), findsOneWidget);
        expect(
          find.text('Aqua Sort Leaderboard is on its way!'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Compete with players around the world and climb the rankings in a future update.',
          ),
          findsOneWidget,
        );

        // Legacy visible leaderboard elements must all be removed
        expect(find.text('Global'), findsNothing);
        expect(find.text('Rewards'), findsNothing);
        expect(find.text('Top Aqua Masters'), findsNothing);
        expect(find.text('No Rankings Yet'), findsNothing);
        expect(find.text('REFRESH'), findsNothing);
        expect(find.byIcon(Icons.refresh_rounded), findsNothing);
        expect(find.text('YOUR RANK'), findsNothing);
        expect(find.text('LIFETIME'), findsNothing);
        expect(find.byIcon(Icons.edit_rounded), findsNothing);
        expect(find.text('TOP 100 PLAYERS'), findsNothing);

        // No fake players or countdown timers
        expect(find.text('CrystalHydra'), findsNothing);
        expect(find.text('AquaKing'), findsNothing);
        expect(find.textContaining('00:'), findsNothing);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '2. Standalone screen supports back navigation and renders ad-free Coming Soon view',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const LeaderboardScreen(),
                      ),
                    );
                  },
                  child: const Text('OPEN LEADERBOARD'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OPEN LEADERBOARD'));
        await tester.pumpAndSettle();

        expect(find.byType(LeaderboardScreen), findsOneWidget);
        expect(find.text('Coming Soon'), findsOneWidget);
        expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);

        expect(
          find.byKey(const ValueKey('adaptive_banner_ad_container')),
          findsNothing,
        );

        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();

        expect(find.byType(LeaderboardScreen), findsNothing);
        expect(find.text('OPEN LEADERBOARD'), findsOneWidget);
      },
    );

    testWidgets(
      '3. Bottom navigation preserves "Leaderboard", trophy icon, Shop/Map tabs, and opens Coming Soon',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(theme: _testTheme(), home: const HomeScreen()),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Verify bottom navigation items stay intact
        expect(find.text('Shop'), findsOneWidget);
        expect(find.text('Map'), findsOneWidget);
        expect(find.text('Leaderboard'), findsOneWidget);
        expect(find.byIcon(Icons.storefront_rounded), findsOneWidget);
        expect(find.byIcon(Icons.location_on_rounded), findsOneWidget);
        expect(find.byIcon(Icons.emoji_events_rounded), findsOneWidget);

        final bottomNavContainer = find.ancestor(
          of: find.text('Leaderboard'),
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.height == 64,
          ),
        );
        expect(bottomNavContainer, findsOneWidget);
        expect(
          find.descendant(
            of: bottomNavContainer,
            matching: find.text('Coming Soon'),
          ),
          findsNothing,
        );

        // Tap Leaderboard tab
        await tester.tap(find.text('Leaderboard'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        // Bottom nav still shows "Leaderboard" (not renamed to Coming Soon)
        expect(
          find.descendant(
            of: bottomNavContainer,
            matching: find.text('Leaderboard'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: bottomNavContainer,
            matching: find.byIcon(Icons.emoji_events_rounded),
          ),
          findsOneWidget,
        );

        // LeaderboardScreen renders Coming Soon without duplicate back button
        expect(find.byType(LeaderboardScreen), findsOneWidget);
        expect(find.text('Coming Soon'), findsOneWidget);
        expect(
          find.text('Aqua Sort Leaderboard is on its way!'),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
        expect(tester.getRect(find.byKey(const ValueKey('leaderboard_coming_soon_card'))).bottom,
            lessThanOrEqualTo(tester.getRect(bottomNavContainer).top));

        // Shop and Map navigation still work unchanged
        await tester.tap(find.text('Shop'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Bottles (20)'), findsOneWidget);

        await tester.tap(find.text('Map'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Play'), findsOneWidget);
      },
    );

    testWidgets(
      '4. Responsive layout renders Coming Soon cleanly across small, phone, and landscape sizes',
      (WidgetTester tester) async {
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        tester.view.devicePixelRatio = 1.0;

        for (final size in const [
          Size(320, 568),
          Size(360, 640),
          Size(412, 915),
          Size(844, 390),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpWidget(
            MaterialApp(
              theme: _testTheme(),
              home: const LeaderboardScreen(showBackButton: true),
            ),
          );
          await tester.pump();

          expect(find.text('Coming Soon'), findsOneWidget);
          expect(
            find.text('Aqua Sort Leaderboard is on its way!'),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('coming_soon_trophy')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      '5. Preserved NicknameDialog validates minimum length, characters, and updates nickname',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(500, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        String? savedNickname;

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: Scaffold(
              body: NicknameDialog(
                currentNickname: 'OldName',
                canChange: true,
                onNicknameSaved: (name) => savedNickname = name,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField), 'AB');
        await tester.pump();
        expect(
          find.text('Nickname must be at least 3 characters'),
          findsOneWidget,
        );

        await tester.enterText(find.byType(TextFormField), 'TidalKnight');
        await tester.pump();
        await tester.tap(find.text('SAVE NICKNAME'));
        await tester.pumpAndSettle();

        expect(savedNickname, equals('TidalKnight'));
      },
    );

    testWidgets(
      '6. Preserved NicknameDialog enforces 7-day cooldown when active',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme(),
            home: Scaffold(
              body: NicknameDialog(
                currentNickname: 'CooldownUser',
                canChange: false,
                daysRemaining: 4,
                onNicknameSaved: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Nickname cooldown active. You can change your name again in 4 days.',
          ),
          findsOneWidget,
        );
        expect(find.text('LOCKED'), findsOneWidget);
      },
    );
  });
}
