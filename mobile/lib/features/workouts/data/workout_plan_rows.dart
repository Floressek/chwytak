import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../domain/workout.dart';

/// Entity type of plan operations in the sync queue.
const workoutPlanEntity = 'workout_plan';

WorkoutTemplate decodePlan(WorkoutPlanRow row) =>
    WorkoutTemplate.fromJson(jsonDecode(row.payload) as Map<String, dynamic>);

WorkoutPlansCompanion encodePlan(WorkoutTemplate plan) =>
    WorkoutPlansCompanion.insert(
      id: plan.id,
      serverId: Value(plan.serverId),
      boardId: plan.boardId,
      isSystem: plan.isSystem,
      ownerId: Value(plan.ownerId),
      name: plan.name,
      payload: jsonEncode(plan.toJson()),
      updatedAt: nowMicros(),
    );
