import 'dart:convert';

import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout_draft.dart';
import 'package:flutter_test/flutter_test.dart';

const _both = [ClimbingFinger.indexFinger, ClimbingFinger.middle];

ExerciseDraft _exercise({bool perSet = false}) {
  final board = initialBoards.first;
  final left = board.holds[0].id;
  final right = board.holds[1].id;
  final draft = const ExerciseDraft(id: 'e', name: 'Zwis')
      .toggleHold(left)
      .toggleHold(right)
      .withHand(left, Hand.right, enabled: false)
      .withHand(right, Hand.left, enabled: false);
  var ready = draft;
  for (final finger in _both) {
    ready = ready
        .toggleFinger(left, Hand.left, finger)
        .toggleFinger(right, Hand.right, finger);
  }
  return ready.withPerSet(perSet);
}

void main() {
  test('every bundled exercise survives the editor unchanged', () {
    for (final plan in initialWorkouts) {
      for (final exercise in plan.exercises) {
        final edited = ExerciseDraft.fromExercise(exercise).toExercise();
        expect(
          edited.copyWith(holdAssignments: const []),
          exercise.copyWith(holdAssignments: const []),
          reason: '${plan.id}/${exercise.id}',
        );
        expect(
          edited.holdAssignments.toSet(),
          exercise.holdAssignments.toSet(),
        );
      }
    }
  });

  test('half-typed numbers survive a stored draft', () {
    final draft = _exercise(perSet: true).copyWith(reps: '', load: '2,');
    final stored = jsonDecode(jsonEncode(draft.toJson()));

    expect(ExerciseDraft.fromJson(stored as Map<String, Object?>), draft);
  });

  test('drafts stored with numbers instead of text still load', () {
    final draft = ExerciseDraft.fromJson({
      'id': 'e',
      'name': 'Zwis',
      'sets': 4,
      'reps': 6,
      'selectedHoldIds': ['a'],
    });

    expect((draft.sets, draft.reps), ('4', '6'));
    expect(draft.holds, {'a'});
  });

  test('per-set mode starts from the shared values and ends on set one', () {
    final shared = _exercise().copyWith(gripType: 'half_crimp', load: '5');

    final perSet = shared.withPerSet(true);

    expect(perSet.holdsBySet, List.filled(3, shared.holds));
    expect(perSet.gripTypeBySet, List.filled(3, 'half_crimp'));
    expect(perSet.loadBySet, List.filled(3, '5'));

    final first = perSet.withLoad('7.5').copyWith(activeSet: 1).withLoad('9');
    final back = first.withPerSet(false);

    expect((back.load, back.perSet), ('7.5', false));
    expect(back.holdsBySet, isEmpty);
  });

  test('more sets copy the last one, half-typed counts change nothing', () {
    final draft = _exercise(perSet: true)
        .copyWith(activeSet: 2)
        .withLoad('4')
        .withSets('5');

    expect(draft.loadBySet, ['', '', '4', '4', '4']);
    expect(draft.withSets('').loadBySet, draft.loadBySet);
    expect(draft.withSets('2').loadBySet, ['', '']);
    expect(draft.withSets('2').activeSet, 1);
  });

  test('the shown set can be copied to every other set', () {
    final draft = _exercise(perSet: true)
        .copyWith(activeSet: 1)
        .withGrip('open_hand')
        .withLoad('3');

    final copied = draft.copyShownSetToOthers();

    expect(copied.gripTypeBySet, List.filled(3, 'open_hand'));
    expect(copied.loadBySet, List.filled(3, '3'));
  });

  test('a deselected hold keeps its finger choice', () {
    final hold = initialBoards.first.holds.first.id;
    final draft = _exercise();

    final again = draft.toggleHold(hold).toggleHold(hold);

    expect(again.assignmentFor(hold), draft.assignmentFor(hold));
  });

  group('the first problem is named', () {
    test('sets without holds, from the first empty one', () {
      final draft = _exercise(perSet: true)
          .copyWith(holdsBySet: [_exercise().holds, {}, {}]);

      final issue = draft.issue(2)!;

      expect((issue.kind, issue.exercise), (DraftIssueKind.setHolds, 2));
      expect(issue.sets, [1, 2]);
      expect(issue.kind.revealsExercise, isTrue);
    });

    test('a used hand without fingers', () {
      final hold = initialBoards.first.holds.first.id;
      final empty = _exercise()
          .toggleFinger(hold, Hand.left, _both.first)
          .toggleFinger(hold, Hand.left, _both.last);

      expect(empty.issue(0)?.kind, DraftIssueKind.fingers);
    });

    test('two holds for one hand in a set', () {
      final right = initialBoards.first.holds[1].id;
      final draft = _exercise()
          .withHand(right, Hand.left, enabled: true)
          .toggleFinger(right, Hand.left, ClimbingFinger.ring);

      expect(draft.issue(0)?.kind, DraftIssueKind.severalHoldsPerHand);
      expect(draft.issue(0)?.sets, [0]);
    });

    test('numbers out of range before holds', () {
      final draft = _exercise().copyWith(reps: '0', holds: const {});

      expect(draft.issue(0)?.kind, DraftIssueKind.reps);
      expect(draft.issue(0)?.kind.revealsExercise, isFalse);
    });

    test('a warm-up out of range once the exercises are fine', () {
      final plan = WorkoutDraft(
        name: 'Plan',
        description: '',
        warmup: '-1',
        boardId: initialBoards.first.id,
        exercises: [_exercise()],
      );

      expect(plan.issue?.kind, DraftIssueKind.warmup);
      expect(plan.copyWith(warmup: '0').issue, isNull);
    });
  });

  test('holds another board lacks are dropped, others stay', () {
    final draft = _exercise();

    expect(draft.limitedTo(initialBoards.first), isNull);
    final moved = draft.limitedTo(initialBoards.last)!;

    expect(moved.holds, isEmpty);
    expect(moved.assignments, isEmpty);
  });
}
