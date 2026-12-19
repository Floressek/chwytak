import 'package:chwytak/app/app_router.dart';
import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/database/database_provider.dart';
import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:chwytak/core/storage/preference_keys.dart';
import 'package:chwytak/core/storage/preferences_store.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/core/theme/app_colors.dart';
import 'package:chwytak/core/theme/app_theme.dart';
import 'package:chwytak/core/utils/formatters.dart';
import 'package:chwytak/features/auth/domain/account_profile.dart';
import 'package:chwytak/features/boards/data/drift_board_repository.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/boards/widgets/board_map.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/history/presentation/training_week.dart';
import 'package:chwytak/features/workouts/application/workouts_providers.dart';
import 'package:chwytak/features/workouts/data/drift_session_repository.dart';
import 'package:chwytak/features/workouts/data/drift_workout_repository.dart';
import 'package:chwytak/features/workouts/data/workout_plan_rows.dart';
import 'package:chwytak/features/workouts/data/workout_plans_dao.dart';
import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
import 'package:chwytak/features/workouts/domain/training_effects.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:chwytak/features/workouts/presentation/hand_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

class _Signals implements TrainingEffects {
  bool awake = false;
  final cues = <TrainingCue>[];
  @override
  void prepare() {}
  @override
  void keepAwake(bool enabled) => awake = enabled;
  @override
  void play(TrainingCue cue) => cues.add(cue);
  @override
  void vibrate({required bool strong}) {}
}

/// One phone: an in-memory database with the bundled boards and plans, one
/// private plan and the last board chosen; signed out.
class _Device {
  _Device({this.signedIn = false}) : db = memoryDatabase() {
    api = fakeClient(backend, refreshToken: signedIn ? 'refresh-0' : null);
    _openDevices.add(this);
  }

  final AppDatabase db;
  final bool signedIn;
  final backend = FakeBackend()..issueTokens();
  late final MobileApiClient api;
  bool _prepared = false;

  /// A session to store before the app opens.
  WorkoutSession? initialSession;

  /// The Google profile a previous sign-in stored.
  AccountProfile? storedProfile;

  Future<void> prepare() async {
    if (_prepared) return;
    _prepared = true;
    await DriftBoardRepository(db, api).seedBuiltIns();
    await DriftWorkoutRepository(db, api).seedBuiltIns();
    await PreferencesStore(db)
        .set(PreferenceKeys.selectedBoardId, initialBoards.last.id);
    await db
        .into(db.workoutPlans)
        .insert(
          encodePlan(
            initialWorkouts.first.copyWith(
              id: 'mine',
              name: 'Testowy plan',
              isSystem: false,
            ),
          ),
        );
    if (initialSession case final session?) {
      await DriftSessionRepository(db).save(session);
    }
    if (storedProfile case final profile?) {
      await PreferencesStore(db)
          .set(PreferenceKeys.accountProfile, profile.encode());
    }
    if (signedIn) {
      await api.initialize();
      // An edit that has not reached the server yet.
      await DriftWorkoutRepository(db, api).save(
        initialWorkouts.first.copyWith(
          id: 'mine',
          name: 'Testowy plan',
          isSystem: false,
        ),
      );
    }
  }

  Future<WorkoutSession?> session() => DriftSessionRepository(db).getLast();

  Future<bool> hasPlan(String id) async =>
      await WorkoutPlansDao(db).byId(id) != null;

  Future<String?> preference(String key) => PreferencesStore(db).get(key);

  /// Makes every later plan write fail, like a full disk.
  Future<void> failPlanWrites() => db.customStatement(
    'CREATE TRIGGER fail_plan_writes BEFORE INSERT ON workout_plans '
    "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
  );
}

/// Closed after each test outside the widget test's fake clock, where
/// closing a database would never finish.
final _openDevices = <_Device>[];

Future<_Device> _open(
  WidgetTester tester, {
  bool narrow = false,
  _Device? device,
  _Signals? signals,
  bool reduceMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(narrow ? 320 : 410, 800);
  addTearDown(tester.view.reset);
  final current = device ?? _Device();
  final effects = signals ?? _Signals();
  // Real time: seeding and signing in await I/O the fake clock never runs.
  await tester.runAsync(current.prepare);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        ...appOverrides(
          database: current.db,
          api: current.api,
          auth: ApiAuthGateway(current.api),
          trainingEffects: () => effects,
        ),
        connectivityProvider.overrideWithValue(null),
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
  return current;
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
  tearDown(() async {
    for (final device in _openDevices) {
      await device.db.close();
    }
    _openDevices.clear();
  });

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
      final device = await _open(tester);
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
      expect(await device.hasPlan('mine'), isTrue);
      await _tap(tester, 'Usuń plan');
      await tester.tap(find.widgetWithText(FilledButton, 'Usuń plan'));
      await tester.pumpAndSettle();
      expect(await device.hasPlan('mine'), isFalse);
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
      expect(label.text.style?.color, AppColors.ink);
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
    final thumb = find.bySemanticsLabel('Lewa ręka, Kciuk');
    await tester.scrollUntilVisible(
      thumb.hitTestable(),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    final hands = find.byType(HandPicker);
    final left = tester.widget<HandPicker>(hands.first).selected;
    final right = tester.widget<HandPicker>(hands.last).selected;
    await tester.tap(thumb);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<HandPicker>(hands.first)
          .selected
          .contains(ClimbingFinger.thumb),
      !left.contains(ClimbingFinger.thumb),
    );
    expect(tester.widget<HandPicker>(hands.last).selected, right);
    final rightThumb = find.bySemanticsLabel('Prawa ręka, Kciuk');
    expect(
      tester.getCenter(thumb).dx,
      greaterThan(tester.getCenter(rightThumb).dx),
    );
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

  testWidgets('an unsaved plan draft comes back when the editor reopens', (
    tester,
  ) async {
    final device = await _open(tester);
    await _tap(tester, 'Nowy plan');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nazwa treningu'),
      'Szkic siłowy',
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      await device.preference(PreferenceKeys.workoutEditorDraft(null)),
      contains('Szkic siłowy'),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, 'Nowy plan');
    expect(find.text('Szkic siłowy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('changing the number of sets resizes per-set settings', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, 'Nowy plan');
    final sets = find.widgetWithText(TextFormField, 'Serie');
    await tester.ensureVisible(sets);
    await tester.pumpAndSettle();
    await tester.enterText(sets, '4');
    await tester.pump();
    await tester.enterText(sets, '2');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('2 serie · 5 powt. · 7 s zwisu'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one set can be set up and copied to the other sets', (
    tester,
  ) async {
    final device = await _open(tester);
    await _tap(tester, 'Treningi');
    await _tap(tester, 'Moje');
    await _tap(tester, 'Testowy plan');
    await tester.tap(find.byTooltip('Edytuj'));
    await tester.pumpAndSettle();
    await _tap(tester, initialWorkouts.first.exercises.first.name);
    await _tap(tester, 'Różne chwyty w seriach');
    final second = find.textContaining('Seria 2 ·');
    await tester.ensureVisible(second);
    await tester.pumpAndSettle();
    await tester.tap(second);
    await tester.pumpAndSettle();
    final load = find.widgetWithText(
      TextFormField,
      'Dodatkowe obciążenie w tej serii (kg)',
    );
    await tester.ensureVisible(load);
    await tester.enterText(load, '2,5');
    await tester.pump();
    await _tap(tester, 'Skopiuj ustawienia do pozostałych serii');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Zapisz plan'));
    await tester.pumpAndSettle();

    final row = await WorkoutPlansDao(device.db).byId('mine');
    final exercise = decodePlan(row!).exercises.first;
    expect(exercise.loadKgBySet, [2.5, 2.5]);
    expect(exercise.holdIdsBySet, hasLength(exercise.sets));
    expect(exercise.holdIdsBySet!.first, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed save keeps the editor usable and says so', (
    tester,
  ) async {
    final device = await _open(tester);
    await device.failPlanWrites();
    await _tap(tester, 'Treningi');
    await _tap(tester, 'Moje');
    await _tap(tester, 'Testowy plan');
    await tester.tap(find.byTooltip('Edytuj'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zapisz plan'));
    await tester.pumpAndSettle();
    expect(
      find.text('Nie udało się zapisać planu. Spróbuj ponownie.'),
      findsOneWidget,
    );
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Zapisz plan'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      ),
    );
    expect(button.onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('saving two favorites together keeps both IDs', () async {
    final db = memoryDatabase();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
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
      final database = _Device();
      await _open(tester, device: database);
      await _tap(tester, 'Treningi');
      await tester.tap(find.byTooltip('Dodaj do ulubionych').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Usuń z ulubionych'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _open(tester, device: database);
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
      final database = _Device();
      final plan = initialWorkouts.last;
      final now = DateTime.utc(2026, 12, 17);
      database.initialSession = WorkoutSession(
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
        status: SessionStatus.completed,
        isPaused: false,
      );
      await _open(tester, device: database, reduceMotion: true);
      await _tap(tester, 'Zobacz plan');
      await _tap(tester, 'Przejdź do treningu');
      expect(find.text('Trening ukończony'), findsOneWidget);
      expect(find.text('PODSUMOWANIE PLANU'), findsOneWidget);
      expect(find.text('5'), findsNWidgets(2));
      await _tap(tester, 'Zapisz w historii');
      await _tap(tester, 'Jeszcze nie');
      expect((await database.session())?.status, SessionStatus.completed);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('rest controls rotate, pause on exit and resume from home', (
    tester,
  ) async {
    final db = _Device();
    final signals = _Signals();
    await _open(tester, device: db, signals: signals);
    await _tap(tester, 'Zobacz plan');
    await _tap(tester, 'Przejdź do treningu');
    expect(signals.awake, isFalse);
    await _tap(tester, 'Rozpocznij trening');
    expect(signals.awake, isTrue);
    await _tap(tester, 'Pomiń etap');
    expect(find.text('+15 s przerwy'), findsNothing);
    await _tap(tester, 'Pomiń etap');
    expect(signals.cues, [TrainingCue.hang, TrainingCue.release]);
    final end = (await db.session())!.phaseEndsAt!;
    tester.view.physicalSize = const Size(740, 330);
    await tester.pumpAndSettle();
    await _tap(tester, '+15 s przerwy');
    expect(
      (await db.session())!.phaseEndsAt,
      end.add(const Duration(seconds: 15)),
    );
    await _tap(tester, 'Pauza');
    expect(signals.awake, isFalse);
    await _tap(tester, 'Wznów');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect((await db.session())!.isPaused, isTrue);
    expect(signals.awake, isFalse);
    tester.view.physicalSize = const Size(410, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Wróć'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Seria 2'), findsOneWidget);
    final id = (await db.session())!.id;
    await _tap(tester, 'Wznów trening');
    expect((await db.session())!.id, id);
    expect((await db.session())!.isPaused, isFalse);
    expect(signals.awake, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect((await db.session())!.isPaused, isTrue);
    expect(signals.awake, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ending the final hang releases the display and clears resume', (
    tester,
  ) async {
    final plan = initialWorkouts.last;
    final now = DateTime.utc(2026, 12, 17);
    final db = _Device()
      ..initialSession = WorkoutSession(
        id: 'last-hang',
        templateId: plan.id,
        boardId: plan.boardId,
        startedAt: now,
        updatedAt: now,
        exerciseIndex: plan.exercises.length - 1,
        setNumber: plan.exercises.last.sets,
        repNumber: plan.exercises.last.reps,
        phase: WorkoutPhase.hang,
        isPaused: true,
        pausedRemainingSeconds: 7,
      );
    final signals = _Signals();
    await _open(tester, device: db, signals: signals);
    await _tap(tester, 'Wznów trening');
    expect(signals.awake, isTrue);
    await _tap(tester, 'Pomiń etap');
    expect(signals.cues, [TrainingCue.release]);
    expect(signals.awake, isFalse);
    expect((await db.session())!.status, SessionStatus.completed);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Wznów trening'), findsNothing);
  });

  testWidgets('muting signals persists without affecting the timer', (
    tester,
  ) async {
    final signals = _Signals();
    final db = _Device();
    await _open(tester, device: db, signals: signals);
    await _tap(tester, 'Zobacz plan');
    await _tap(tester, 'Przejdź do treningu');
    await tester.tap(find.byTooltip('Wycisz sygnały'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Rozpocznij trening');
    await _tap(tester, 'Pomiń etap');
    expect((await db.session())!.phase, WorkoutPhase.hang);
    expect(signals.cues, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, 'Przejdź do treningu');
    expect(find.byTooltip('Włącz sygnały'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('signing out warns about unsent changes and clears the account', (
    tester,
  ) async {
    final device = _Device(signedIn: true)
      ..storedProfile = AccountProfile(
        email: 'climber@example.com',
        displayName: 'Ada Climber',
      );
    device.backend.on('POST /auth/logout', (_) => const FakeResponse(204));
    await _open(tester, device: device);
    await _tap(tester, 'Profil');
    expect(find.text('Ada Climber'), findsOneWidget);
    expect(find.text('climber@example.com'), findsOneWidget);
    await _tap(tester, 'Wyloguj się');
    expect(find.text('Niewysłane zmiany'), findsOneWidget);
    await _tap(tester, 'Anuluj');
    expect(find.text('Wyloguj się'), findsOneWidget);
    expect(await device.hasPlan('mine'), isTrue);

    await _tap(tester, 'Wyloguj się');
    await _tap(tester, 'Wyloguj mimo to');

    expect(
      find.text('Wylogowano. Dane konta usunięto z tego urządzenia.'),
      findsOneWidget,
    );
    expect(find.text('Zaloguj przez Google'), findsOneWidget);
    // Signing out left the list scrolled past the account card.
    expect(find.text('Tryb lokalny', skipOffstage: false), findsOneWidget);
    expect(find.text('Ada Climber', skipOffstage: false), findsNothing);
    expect(await device.hasPlan('mine'), isFalse);
    expect(device.backend.calls, contains('POST /auth/logout'));
    await tester.pumpWidget(const SizedBox());
  });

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
