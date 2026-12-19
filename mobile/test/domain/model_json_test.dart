import 'dart:convert';

import 'package:chwytak/features/boards/domain/board.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:chwytak/features/workouts/domain/workout_set.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mirrors how the local cache and the sync queue store models.
Map<String, dynamic> _throughText(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

void main() {
  test('a synced plan with per-set settings survives text storage', () {
    final plan = WorkoutTemplate(
      id: 'plan',
      name: 'Repeaters',
      subtitle: 'Mój trening',
      description: 'Opis',
      level: WorkoutLevel.advanced,
      goal: 'Siła',
      boardId: 'beastmaker-2000',
      warmupSeconds: 300,
      isSystem: false,
      createdAt: DateTime.utc(2026, 12, 1, 10),
      serverId: 'server-plan',
      serverVersion: 3,
      activeServerVersion: 2,
      ownerId: 'owner',
      hangboardVersion: 4,
      hasVideo: true,
      exercises: const [
        WorkoutExercise(
          id: 'exercise',
          name: 'Pockets',
          description: '',
          holdIds: ['a'],
          holdIdsBySet: [
            ['a'],
            ['b'],
          ],
          holdAssignments: [
            HoldAssignment(
              holdId: 'a',
              leftHand: HandGripConfiguration(
                fingers: [ClimbingFinger.indexFinger, ClimbingFinger.middle],
              ),
              rightHand: HandGripConfiguration(enabled: false),
            ),
          ],
          sets: 2,
          reps: 5,
          hangSeconds: 7,
          restSeconds: 3,
          setRestSeconds: 120,
          gripType: 'half_crimp',
          loadKg: 0,
          gripTypeBySet: ['half_crimp', null],
          loadKgBySet: [0, 2.5],
        ),
      ],
      serverSets: const [
        WorkoutSet(
          repetitions: 5,
          hangDurationSeconds: 7,
          restBetweenRepetitionsSeconds: 3,
          restAfterSetSeconds: 120,
          grips: [
            SetGrip(
              hand: Hand.left,
              holdId: 'a',
              fingers: [ClimbingFinger.indexFinger, ClimbingFinger.middle],
            ),
          ],
        ),
      ],
    );

    expect(WorkoutTemplate.fromJson(_throughText(plan.toJson())), plan);
  });

  test('paused and running sessions survive text storage', () {
    final running = WorkoutSession(
      id: 'session',
      templateId: 'plan',
      boardId: 'beastmaker-1000',
      startedAt: DateTime.utc(2026, 12, 1, 10),
      updatedAt: DateTime.utc(2026, 12, 1, 10, 5),
      exerciseIndex: 1,
      setNumber: 2,
      repNumber: 3,
      phase: WorkoutPhase.setRest,
      isPaused: false,
      phaseEndsAt: DateTime.utc(2026, 12, 1, 10, 6, 30, 250),
    );
    final paused = running.copyWith(
      isPaused: true,
      phaseEndsAt: null,
      pausedRemainingSeconds: 42,
    );
    final recorded = running.copyWith(
      phase: WorkoutPhase.completed,
      completedAt: DateTime.utc(2026, 12, 1, 10, 20),
      status: SessionStatus.recorded,
    );

    for (final session in [running, paused, recorded]) {
      expect(WorkoutSession.fromJson(_throughText(session.toJson())), session);
    }
  });

  test('bundled boards and history entries survive text storage', () {
    final angled = initialBoards.first.copyWith(
      holds: const [
        HoldDefinition(
          id: 'angled',
          label: 'Skośny chwyt',
          shape: HoldShape.slope,
          left: 0.1,
          top: 0.2,
          width: 0.3,
          height: 0.1,
          polygon: [
            HoldPoint(x: 0.1, y: 0.2),
            HoldPoint(x: 0.4, y: 0.25),
            HoldPoint(x: 0.35, y: 0.3),
          ],
        ),
      ],
    );
    for (final board in [...initialBoards, angled]) {
      expect(BoardDefinition.fromJson(_throughText(board.toJson())), board);
    }
    final execution = WorkoutExecution(
      id: 'execution',
      workoutLocalId: 'plan',
      workoutVersion: 2,
      performedAt: DateTime.utc(2026, 12, 1, 11),
      serverExecutionId: 'server-execution',
      isSynced: true,
    );
    expect(
      WorkoutExecution.fromJson(_throughText(execution.toJson())),
      execution,
    );
  });
}
