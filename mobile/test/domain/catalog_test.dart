import 'package:chwytak/features/boards/domain/board.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('catalog contains exactly the two offline MVP boards', () {
    expect(initialBoards.map((board) => board.id).toSet(), {
      'beastmaker-1000',
      'beastmaker-2000',
    });
    expect(initialBoards, hasLength(2));
    expect(initialBoards.every((board) => board.holds.isNotEmpty), isTrue);
    expect(initialBoards.every((board) => !board.isVerified), isTrue);
    expect(
      initialBoards.every(
        (board) => board.photoAsset?.startsWith('assets/boards/') == true,
      ),
      isTrue,
    );
    expect(initialBoards.every((board) => board.photoUrl == null), isTrue);

    for (final board in initialBoards) {
      final restored = BoardDefinition.fromJson(board.toJson());
      expect(restored.photoAsset, board.photoAsset);
      expect(restored.photoAspectRatio, board.photoAspectRatio);
      expect(
        restored.holds.map((hold) => hold.id),
        board.holds.map((hold) => hold.id),
      );
      for (final hold in board.holds) {
        expect(hold.left, greaterThanOrEqualTo(0));
        expect(hold.top, greaterThanOrEqualTo(0));
        expect(hold.width, greaterThan(0));
        expect(hold.height, greaterThan(0));
        expect(hold.left + hold.width, lessThanOrEqualTo(1));
        expect(hold.top + hold.height, lessThanOrEqualTo(1));
        final restoredHold = restored.holds.firstWhere(
          (item) => item.id == hold.id,
        );
        expect(
          restoredHold.polygon?.map((point) => point.toJson()).toList(),
          hold.polygon?.map((point) => point.toJson()).toList(),
        );
        for (final point in hold.polygon ?? const <HoldPoint>[]) {
          expect(point.x, inInclusiveRange(0, 1));
          expect(point.y, inInclusiveRange(0, 1));
        }
      }
    }
  });

  test(
    'default workout library only references holds in the current boards',
    () {
      expect(
        initialWorkouts.map((workout) => workout.id),
        containsAll(['starter-adaptation', 'repeaters-7-3', 'max-hangs']),
      );
      expect(initialWorkouts.every((workout) => workout.isSystem), isTrue);
      expect(
        initialWorkouts.every((workout) => workout.exercises.isNotEmpty),
        isTrue,
      );
      expect(initialWorkouts.first.level, WorkoutLevel.beginner);
      expect(initialWorkouts.last.level, WorkoutLevel.advanced);

      for (final workout in initialWorkouts) {
        final board = initialBoards.firstWhere(
          (item) => item.id == workout.boardId,
        );
        for (final exercise in workout.exercises) {
          expect(exercise.allHoldIds, isNotEmpty);
          expect(
            exercise.allHoldIds.every(
              (id) => board.holds.any((hold) => hold.id == id),
            ),
            isTrue,
          );
        }
      }
    },
  );
}
