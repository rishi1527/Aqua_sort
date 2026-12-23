import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:water_sort_game/main.dart';
import 'package:water_sort_game/screens/home_screen.dart';
import 'package:water_sort_game/services/auth_service.dart';
import 'package:water_sort_game/services/game_service.dart';
import 'package:water_sort_game/services/offline_sync_service.dart';
import 'package:water_sort_game/services/storage_stub.dart';

void main() {
  setUp(() {
    GameService.instance.setStorageAdapterForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.setStorageForTesting(InMemoryStorageAdapter());
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.setStorageForTesting(InMemoryStorageAdapter());
    AuthService.instance.clearForTesting();
    GameService.instance.disableMidnightTimerForTesting();
    GameService.instance.resetProgress();
  });

  tearDown(() {
    GameService.instance.cancelMidnightTimerForTesting();
    GameService.instance.resetProgress();
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
  });

  group('Unlock All Levels removal verification', () {
    test('levels unlock only through normal gameplay progression', () {
      final gameService = GameService.instance;
      expect(gameService.isLevelUnlocked(1), isTrue);
      expect(gameService.isLevelUnlocked(2), isFalse);
      expect(gameService.isLevelUnlocked(100), isFalse);

      gameService.completeLevel(1, 5);
      expect(gameService.isLevelUnlocked(2), isTrue);
      expect(gameService.isLevelUnlocked(3), isFalse);
    });

    testWidgets(
      'HomeScreen settings does not contain Unlock All Levels toggle',
      (WidgetTester tester) async {
        await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.byIcon(Icons.settings_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Unlock All Levels (Testing)'), findsNothing);
        expect(find.text('Sound Effects'), findsOneWidget);
        expect(find.text('Haptic Feedback'), findsOneWidget);
        expect(find.text('Reset Progress'), findsOneWidget);
      },
    );

    testWidgets(
      'WaterSortScreen settings does not contain Unlock All Levels toggle',
      (WidgetTester tester) async {
        await tester.pumpWidget(const MaterialApp(home: WaterSortScreen()));
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.byIcon(Icons.settings_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Unlock All Levels (Testing)'), findsNothing);
        expect(find.text('Sound Effects'), findsOneWidget);
        expect(find.text('Haptic Feedback'), findsOneWidget);
      },
    );
  });
}
