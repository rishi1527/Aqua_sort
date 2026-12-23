import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:water_sort_game/screens/journey_screen.dart';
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
    OfflineSyncService.instance.clearForTesting();
    AuthService.instance.clearForTesting();
  });

  group('JourneyScreen Layout & Responsiveness', () {
    testWidgets(
      'renders all chapter cards on narrow 360x640 screen without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(const MaterialApp(home: JourneyScreen()));

        // Verify header
        expect(find.text('Journey'), findsOneWidget);
        expect(find.text('Explore your progress'), findsOneWidget);

        // Verify each chapter card renders exactly once (no duplicates)
        expect(find.text('Chapter 1: Tranquil Waters'), findsOneWidget);
        expect(find.text('Chapter 2: Coral Lagoon'), findsOneWidget);
        expect(find.text('Chapter 3: Bioluminescent Abyss'), findsOneWidget);

        // Verify level-range labels are present and visible
        expect(find.text('Lv 1 - 10'), findsOneWidget);
        expect(find.text('Lv 11 - 20'), findsOneWidget);
        expect(find.text('Lv 21 - 30'), findsOneWidget);

        // Scroll down to check chapters 4 and 5
        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await tester.pump();

        expect(find.text('Chapter 4: Crystal Fjord'), findsOneWidget);
        expect(find.text('Chapter 5: Celestial Tide'), findsOneWidget);
        expect(find.text('Lv 31 - 40'), findsOneWidget);
        expect(find.text('Lv 41 - 50'), findsOneWidget);

        // Scroll down further to check Chapter 6
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pump();

        expect(find.text('Chapter 6: Mystic Caverns'), findsOneWidget);
        expect(find.text('Lv 51 - 60'), findsOneWidget);

        // Scroll to the bottom to check Chapter 10
        await tester.drag(find.byType(ListView), const Offset(0, -1400));
        await tester.pump();

        expect(find.text('Chapter 10: Infinity Ocean'), findsOneWidget);
        expect(find.text('Lv 91 - 100'), findsOneWidget);
      },
    );

    testWidgets('renders on ultra-narrow 320x568 screen without overflow', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: JourneyScreen()));

      expect(find.byType(JourneyScreen), findsOneWidget);

      // Chapter 1 is in view initially
      expect(find.text('Chapter 1: Tranquil Waters'), findsOneWidget);
      expect(find.text('Lv 1 - 10'), findsOneWidget);

      // Scroll down to bring Chapter 3 into view on short screen
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pump();

      expect(find.text('Chapter 3: Bioluminescent Abyss'), findsOneWidget);
      expect(find.text('Lv 21 - 30'), findsOneWidget);

      // Ensure level-range label is positioned to the right of chapter title
      final titleTopLeft = tester.getTopLeft(
        find.text('Chapter 3: Bioluminescent Abyss'),
      );
      final labelTopLeft = tester.getTopLeft(find.text('Lv 21 - 30'));
      expect(labelTopLeft.dx, greaterThan(titleTopLeft.dx));
    });

    testWidgets('renders on standard 412x915 screen without overflow', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: JourneyScreen()));

      expect(find.byType(JourneyScreen), findsOneWidget);
      expect(find.text('Chapter 3: Bioluminescent Abyss'), findsOneWidget);
      expect(find.text('Lv 21 - 30'), findsOneWidget);
    });
  });

}
