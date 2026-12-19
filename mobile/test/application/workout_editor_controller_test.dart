import 'dart:convert';

import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/storage/preference_keys.dart';
import 'package:chwytak/core/storage/preferences_store.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/features/workouts/application/workout_editor_controller.dart';
import 'package:chwytak/features/workouts/application/workouts_providers.dart';
import 'package:chwytak/features/workouts/data/workout_plan_rows.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout_draft.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  final plan = initialWorkouts.first.copyWith(
    id: 'mine',
    isSystem: false,
    serverId: 'srv-mine',
    serverVersion: 3,
  );
  late AppDatabase db;
  late ProviderContainer container;
  ProviderSubscription<EditorState>? screen;

  Future<WorkoutEditorController> open(String? id) async {
    screen = container.listen(workoutEditorProvider(id), (_, _) {});
    for (var i = 0; i < 100 && screen!.read().draft == null; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(screen!.read().draft, isNotNull);
    return container.read(workoutEditorProvider(id).notifier);
  }

  EditorState state() => screen!.read();

  Future<String?> storedDraft(String? id) =>
      PreferencesStore(db).get(PreferenceKeys.workoutEditorDraft(id));

  void close() {
    screen?.close();
    screen = null;
  }

  setUp(() async {
    db = memoryDatabase();
    final api = fakeClient(FakeBackend());
    container = ProviderContainer(
      overrides: [
        ...appOverrides(database: db, api: api, auth: ApiAuthGateway(api)),
        connectivityProvider.overrideWithValue(null),
      ],
      retry: (_, _) => null,
    );
    await warmUp(container);
    await db.into(db.workoutPlans).insert(encodePlan(plan));
  });

  tearDown(() async {
    close();
    container.dispose();
    await db.close();
  });

  test('a problem is returned and opens the exercise concerned', () async {
    final editor = await open(null);

    final result = await editor.save();

    expect(result, isA<EditorRejected>());
    expect((result! as EditorRejected).issue.kind, DraftIssueKind.holds);
    expect(state().draft!.exercises.single.expanded, isTrue);
    expect(state().revision, 1);
  });

  test('edits come back as a draft when the editor reopens', () async {
    final editor = await open(null);

    editor.edit((draft) => draft.copyWith(name: 'Szkic', warmup: '1'));
    close();
    for (var i = 0; i < 100 && await storedDraft(null) == null; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    await open(null);

    expect((state().draft!.name, state().draft!.warmup), ('Szkic', '1'));
  });

  test('leaving without a change stores no draft', () async {
    final editor = await open('mine');
    editor.setExpanded(0, expanded: true);

    close();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(await storedDraft('mine'), isNull);
  });

  test('a draft for a missing board keeps only holds that exist', () async {
    final known = ExerciseDraft.fromExercise(plan.exercises.first);
    final stored = known.copyWith(reps: '9').toggleHold('retired-hold');
    await PreferencesStore(db).set(
      PreferenceKeys.workoutEditorDraft('mine'),
      jsonEncode(
        WorkoutDraft(
          name: 'Szkic',
          description: '',
          warmup: '60',
          boardId: 'gone',
          exercises: [stored],
        ).toJson(),
      ),
    );

    await open('mine');

    final draft = state().draft!;
    expect(state().requiresBoardRemap, isTrue);
    expect((draft.boardId, draft.name), (plan.boardId, 'Szkic'));
    expect(draft.exercises.single.reps, '9');
    expect(draft.exercises.single.allHolds, known.allHolds);
    expect(draft.exercises.single.assignments, known.assignments);
  });

  test('a draft this version cannot read is ignored', () async {
    await PreferencesStore(db)
        .set(PreferenceKeys.workoutEditorDraft('mine'), '{"exercises": []}');

    await open('mine');

    expect(state().draft!.name, plan.name);
    expect(state().requiresBoardRemap, isFalse);
  });

  test('saving keeps the server identity and removes the draft', () async {
    final editor = await open('mine');
    editor.edit((draft) => draft.copyWith(name: 'Nowa nazwa'));

    final result = await editor.save();

    expect(result, isA<EditorSaved>());
    final saved = await container
        .read(workoutRepositoryProvider)
        .getById('mine');
    expect(
      (saved?.name, saved?.serverId, saved?.serverVersion),
      ('Nowa nazwa', 'srv-mine', 3),
    );
    close();
    await Future<void>.delayed(Duration.zero);
    expect(await storedDraft('mine'), isNull);
  });

  test('a plan keeps at least one exercise', () async {
    final editor = await open(null)
      ..addExercise();
    expect(state().draft!.exercises.last.name, 'Ćwiczenie 2');

    editor
      ..removeExercise(0)
      ..removeExercise(0);

    expect(state().draft!.exercises.single.name, 'Ćwiczenie 2');
  });
}
