import 'package:chwytak/app/app_router.dart';
import 'package:chwytak/app/app_state.dart';
import 'package:chwytak/app/providers.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/theme/app_theme.dart';
import 'package:chwytak/core/utils/formatters.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/boards/widgets/board_map.dart';
import 'package:chwytak/features/history/presentation/training_week.dart';
import 'package:chwytak/features/workouts/domain/models.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _Controller extends AppController {
  String? deleted;
  @override
  AppState build() => AppState(
    boards: initialBoards,
    workouts: [
      ...initialWorkouts,
      initialWorkouts.first.copyWith(
        id: 'mine',
        name: 'Testowy plan',
        isSystem: false,
      ),
    ],
    executions: const [],
    selectedBoardId: initialBoards.last.id,
    lastWorkoutId: null,
    themeMode: ThemeMode.dark,
    pendingSyncCount: 0,
    conflictSyncCount: 0,
    isAuthenticated: false,
  );

  @override
  Future<void> selectWorkout(String workoutId) async {
    state = state.copyWith(lastWorkoutId: workoutId);
  }

  @override
  Future<void> deleteWorkout(String workoutId) async {
    deleted = workoutId;
  }
}

class _Database extends Fake implements AppDatabase {
  WorkoutSession? saved;
  final preferences = <String, String>{};
  @override
  Future<WorkoutSession?> getLastSession() async => saved;
  @override
  Future<void> saveSession(WorkoutSession session) async {
    saved = session;
  }

  @override
  Future<void> setPreference(String preferenceKey, String value) async {
    preferences[preferenceKey] = value;
  }

  @override
  Future<String?> getPreference(String preferenceKey) async =>
      preferences[preferenceKey];
}

Future<_Controller> _open(
  WidgetTester tester, {
  bool narrow = false,
  _Database? database,
  bool reduceMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(narrow ? 320 : 410, 800);
  addTearDown(tester.view.reset);
  final controller = _Controller();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appControllerProvider.overrideWith(() => controller),
        databaseProvider.overrideWithValue(database ?? _Database()),
      ],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp.router(
          theme: narrow ? AppTheme.light() : AppTheme.dark(),
          routerConfig: ref.watch(routerProvider),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduceMotion,
              textScaler: TextScaler.linear(narrow ? 1.35 : 1),
            ),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('pl_PL'));

  test('Polish labels handle teen exceptions', () {
    expect([1, 2, 12, 23].map(setsLabel), [
      '1 seria',
      '2 serie',
      '12 serii',
      '23 serie',
    ]);
  });

  testWidgets('week counts local sessions across a year boundary', (
    tester,
  ) async {
    final dates = [
      DateTime(2026, 12, 27, 23),
      DateTime(2026, 12, 28),
      DateTime(2027, 1, 3, 23),
      DateTime(2027, 1, 4),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrainingWeek(
            today: DateTime(2027, 1, 3),
            executions: [
              for (final date in dates)
                WorkoutExecution(
                  id: date.toString(),
                  workoutLocalId: 'mine',
                  workoutVersion: 1,
                  performedAt: date.toUtc(),
                ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('2 treningi'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
  });

  testWidgets(
    'selected board leads to matching plan and explicit timer controls',
    (tester) async {
      await _open(tester);
      expect(find.text('Max Hangs'), findsOneWidget);
      await _tap(tester, 'Zobacz plan');
      expect(find.text('Usuń plan'), findsNothing);
      await _tap(tester, 'Przejdź do treningu');
      await _tap(tester, 'Rozpocznij trening');
      expect(find.text('Dalej • Zwis • 7 s'), findsOneWidget);
      await _tap(tester, 'Pauza');
      expect(find.text('Pauza • Rozgrzewka'), findsOneWidget);
      await _tap(tester, 'Wznów');
      await _tap(tester, 'Pomiń etap');
      expect(
        find.text('Dalej • Przerwa między seriami • 180 s'),
        findsOneWidget,
      );
      await _tap(tester, 'Pauza');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'board search resets and private deletion requires confirmation',
    (tester) async {
      final controller = await _open(tester);
      await _tap(tester, 'Treningi');
      await tester.enterText(find.byType(TextField), '2000');
      await tester.pumpAndSettle();
      expect(find.text('Max Hangs'), findsOneWidget);
      expect(find.text('Repeaters 7:3'), findsNothing);
      await _tap(tester, 'Moje');
      await _tap(tester, 'Wyczyść filtry');
      await _tap(tester, 'Moje');
      await _tap(tester, 'Testowy plan');
      await tester.scrollUntilVisible(
        find.text('Usuń plan'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, 'Usuń plan');
      expect(
        find.textContaining('historię treningów i nagrania'),
        findsOneWidget,
      );
      await _tap(tester, 'Anuluj');
      expect(controller.deleted, isNull);
      await _tap(tester, 'Usuń plan');
      await tester.tap(find.widgetWithText(FilledButton, 'Usuń plan'));
      await tester.pumpAndSettle();
      expect(controller.deleted, 'mine');
    },
  );

  testWidgets('scrolling from a hold does not select it', (tester) async {
    final board = initialBoards.first;
    var selected = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              BoardMap(board: board, onHoldTap: (_) => selected = true),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(BoardMap));
    final hold = board.holds.first;
    final start = Offset(
      rect.width * (hold.left + hold.width / 2),
      rect.height * (hold.top + hold.height / 2),
    );
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 150));
    await gesture.moveBy(const Offset(0, -100));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selected, isFalse);
  });

  testWidgets(
    'selected filter has a dark label against the bright background',
    (tester) async {
      await _open(tester);
      await _tap(tester, 'Treningi');
      final label = tester.widget<RichText>(
        find.descendant(
          of: find.text('Wszystkie'),
          matching: find.byType(RichText),
        ),
      );
      expect(label.text.style?.color, AppTheme.ink);
    },
  );

  testWidgets('list selection and highlighted holds stay in sync', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, 'Nowy plan');
    await tester.scrollUntilVisible(
      find.text('Wybierz z listy').hitTestable(),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _tap(tester, 'Wybierz z listy');
    final hold = initialBoards.last.holds.first;
    await _tap(tester, hold.label);
    expect(
      tester.widget<BoardMap>(find.byType(BoardMap)).selectedHoldIds,
      contains(hold.id),
    );
    expect(find.text('Wybrane chwyty (1)'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancelling a board change preserves the current grips', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, 'Treningi');
    await _tap(tester, 'Moje');
    await _tap(tester, 'Testowy plan');
    await tester.tap(find.byTooltip('Edytuj'));
    await tester.pumpAndSettle();
    await _tap(tester, initialBoards.first.name);
    await tester.tap(find.text(initialBoards.last.name).last);
    await tester.pumpAndSettle();
    await _tap(tester, 'Anuluj');
    expect(find.text(initialBoards.first.name), findsOneWidget);
    await _tap(tester, initialWorkouts.first.exercises.first.name);
    await tester.scrollUntilVisible(
      find.text('Wybrane chwyty (2)').hitTestable(),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester.widget<BoardMap>(find.byType(BoardMap)).selectedHoldIds,
      hasLength(2),
    );
    await tester.pumpWidget(const SizedBox());
  });

  test('saving two favorites together keeps both IDs', () async {
    final database = _Database();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    final favorites = container.read(favoritePlansProvider.notifier);
    await Future.wait([favorites.toggle('first'), favorites.toggle('second')]);
    container.invalidate(favoritePlansProvider);
    expect(await container.read(favoritePlansProvider.future), {
      'first',
      'second',
    });
  });

  testWidgets(
    'favorites persist across launches and can be removed from details',
    (tester) async {
      final database = _Database();
      await _open(tester, database: database);
      await _tap(tester, 'Treningi');
      await tester.tap(find.byTooltip('Dodaj do ulubionych').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Usuń z ulubionych'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _open(tester, database: database);
      await _tap(tester, 'Treningi');
      await _tap(tester, 'Ulubione');
      expect(find.text('Repeaters 7:3'), findsNothing);
      await _tap(tester, initialWorkouts.first.name);
      await tester.tap(find.byTooltip('Usuń z ulubionych'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Wróć'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Dodaj plan do ulubionych'), findsOneWidget);
    },
  );

  testWidgets('quick filters combine and reset even when collapsed', (
    tester,
  ) async {
    await _open(tester, reduceMotion: true);
    await _tap(tester, 'Treningi');
    await tester.tap(find.byTooltip('Więcej filtrów'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Do 15 min');
    expect(find.text('Max Hangs'), findsNothing);
    expect(find.text('Repeaters 7:3'), findsOneWidget);
    await _tap(tester, 'Moja tablica');
    await tester.tap(find.byTooltip('Ukryj filtry'));
    await tester.pumpAndSettle();
    expect(find.text('Brak pasujących planów'), findsOneWidget);
    await _tap(tester, 'Wyczyść filtry');
    expect(find.text('Max Hangs'), findsOneWidget);
    expect(find.text('Do 15 min'), findsNothing);
  });

  testWidgets(
    'finished session shows plan totals without automatically recording it',
    (tester) async {
      final database = _Database();
      final plan = initialWorkouts.last;
      final now = DateTime.utc(2026, 12, 17);
      database.saved = WorkoutSession(
        id: 'done',
        templateId: plan.id,
        boardId: plan.boardId,
        startedAt: now,
        updatedAt: now,
        completedAt: now,
        exerciseIndex: 0,
        setNumber: 5,
        repNumber: 1,
        phase: WorkoutPhase.completed,
        status: 'completed',
        isPaused: false,
      );
      await _open(tester, database: database, reduceMotion: true);
      await _tap(tester, 'Zobacz plan');
      await _tap(tester, 'Przejdź do treningu');
      expect(find.text('Trening ukończony'), findsOneWidget);
      expect(find.text('PODSUMOWANIE PLANU'), findsOneWidget);
      expect(find.text('5'), findsNWidgets(2));
      await _tap(tester, 'Zapisz w historii');
      await _tap(tester, 'Jeszcze nie');
      expect(database.saved?.status, 'completed');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('main screens fit a small phone with large text', (tester) async {
    await _open(tester, narrow: true);
    for (final tab in ['Profil', 'Historia', 'Tablice', 'Treningi']) {
      await _tap(tester, tab);
      expect(tester.takeException(), isNull);
    }
    await _tap(tester, 'Nowy plan');
    expect(find.text('Zapisz plan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
