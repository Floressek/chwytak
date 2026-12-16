enum WorkoutLevel { beginner, intermediate, advanced }

enum WorkoutPhase { warmup, hang, repRest, setRest, exerciseRest, completed }

enum HoldShape { unknown, edge, pocket, jug, slope, pinch, rail }

enum ClimbingFinger { thumb, indexFinger, middle, ring, little }

class HoldPoint {
  const HoldPoint({required this.x, required this.y});

  factory HoldPoint.fromJson(Map<String, Object?> json) => HoldPoint(
    x: (json['x']! as num).toDouble(),
    y: (json['y']! as num).toDouble(),
  );

  final double x;
  final double y;

  Map<String, Object?> toJson() => {'x': x, 'y': y};
}

class HoldDefinition {
  const HoldDefinition({
    required this.id,
    required this.label,
    required this.shape,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.polygon,
  });

  factory HoldDefinition.fromJson(Map<String, Object?> json) => HoldDefinition(
    id: json['id']! as String,
    label: json['label']! as String,
    shape: HoldShape.values.byName(json['shape']! as String),
    left: (json['left']! as num).toDouble(),
    top: (json['top']! as num).toDouble(),
    width: (json['width']! as num).toDouble(),
    height: (json['height']! as num).toDouble(),
    polygon: (json['polygon'] as List<Object?>?)
        ?.map((point) => HoldPoint.fromJson(point! as Map<String, Object?>))
        .toList(),
  );

  final String id;
  final String label;
  final HoldShape shape;
  final double left;
  final double top;
  final double width;
  final double height;

  /// Optional normalized polygon for angled/irregular holds. When absent,
  /// the normalized rectangle (left/top/width/height) is used.
  final List<HoldPoint>? polygon;

  bool contains(double x, double y) {
    final points = polygon;
    if (points == null || points.length < 3) {
      return x >= left && x <= left + width && y >= top && y <= top + height;
    }

    var inside = false;
    var previous = points.length - 1;
    for (var current = 0; current < points.length; current++) {
      final a = points[current];
      final b = points[previous];
      final intersects =
          (a.y > y) != (b.y > y) &&
          x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x;
      if (intersects) inside = !inside;
      previous = current;
    }
    return inside;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'shape': shape.name,
    'left': left,
    'top': top,
    'width': width,
    'height': height,
    'polygon': polygon?.map((point) => point.toJson()).toList(),
  };
}

class BoardDefinition {
  const BoardDefinition({
    required this.id,
    required this.name,
    required this.manufacturer,
    required this.description,
    required this.holds,
    this.photoAsset,
    this.photoUrl,
    this.photoSource,
    this.sourcePageUrl,
    this.photoAspectRatio = 1,
    this.isVerified = false,
    this.isAvailable = true,
    this.serverVersion = 1,
  });

  factory BoardDefinition.fromJson(Map<String, Object?> json) =>
      BoardDefinition(
        id: json['id']! as String,
        name: json['name']! as String,
        manufacturer: json['manufacturer']! as String,
        description: json['description']! as String,
        holds: (json['holds']! as List<Object?>)
            .map(
              (hold) => HoldDefinition.fromJson(hold! as Map<String, Object?>),
            )
            .toList(),
        photoAsset: json['photoAsset'] as String?,
        photoUrl: json['photoUrl'] as String?,
        photoSource: json['photoSource'] as String?,
        sourcePageUrl: json['sourcePageUrl'] as String?,
        photoAspectRatio: (json['photoAspectRatio'] as num?)?.toDouble() ?? 1,
        isVerified: json['isVerified'] as bool? ?? false,
        isAvailable: json['isAvailable'] as bool? ?? true,
        serverVersion: json['serverVersion'] as int? ?? 1,
      );

  final String id;
  final String name;
  final String manufacturer;
  final String description;
  final List<HoldDefinition> holds;

  /// Bundled asset so the hangboard remains available without a network.
  final String? photoAsset;

  /// Legacy field retained for backwards-compatible local cache decoding.
  final String? photoUrl;
  final String? photoSource;
  final String? sourcePageUrl;
  final double photoAspectRatio;
  final bool isVerified;
  final bool isAvailable;
  final int serverVersion;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'manufacturer': manufacturer,
    'description': description,
    'holds': holds.map((hold) => hold.toJson()).toList(),
    'photoAsset': photoAsset,
    'photoUrl': photoUrl,
    'photoSource': photoSource,
    'sourcePageUrl': sourcePageUrl,
    'photoAspectRatio': photoAspectRatio,
    'isVerified': isVerified,
    'isAvailable': isAvailable,
    'serverVersion': serverVersion,
  };
}

class HandGripConfiguration {
  const HandGripConfiguration({this.enabled = true, this.fingers = const []});

  factory HandGripConfiguration.fromJson(Map<String, Object?> json) =>
      HandGripConfiguration(
        enabled: json['enabled'] as bool? ?? true,
        fingers: (json['fingers'] as List<Object?>? ?? const [])
            .whereType<String>()
            .map(
              (value) => ClimbingFinger.values.byName(
                value == 'index' ? 'indexFinger' : value,
              ),
            )
            .toList(),
      );

  final bool enabled;
  final List<ClimbingFinger> fingers;

  HandGripConfiguration copyWith({
    bool? enabled,
    List<ClimbingFinger>? fingers,
  }) => HandGripConfiguration(
    enabled: enabled ?? this.enabled,
    fingers: fingers ?? this.fingers,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'fingers': fingers
        .map(
          (finger) =>
              finger == ClimbingFinger.indexFinger ? 'index' : finger.name,
        )
        .toList(),
  };
}

/// One hold can be configured independently for the left and right hand.
/// Finger selections are stored per hold, not globally for the whole workout.
class HoldAssignment {
  const HoldAssignment({
    required this.holdId,
    required this.leftHand,
    required this.rightHand,
  });

  factory HoldAssignment.empty(String holdId) => HoldAssignment(
    holdId: holdId,
    leftHand: const HandGripConfiguration(),
    rightHand: const HandGripConfiguration(),
  );

  /// Migration placeholder for legacy plans without finger metadata. Both
  /// hands remain enabled, but the user must explicitly choose the fingers;
  /// this avoids silently assuming that a pocket accepts four fingers.
  factory HoldAssignment.legacy(String holdId) => HoldAssignment.empty(holdId);

  factory HoldAssignment.fromJson(Map<String, Object?> json) => HoldAssignment(
    holdId: json['holdId']! as String,
    leftHand: HandGripConfiguration.fromJson(
      json['leftHand'] as Map<String, Object?>? ?? const {},
    ),
    rightHand: HandGripConfiguration.fromJson(
      json['rightHand'] as Map<String, Object?>? ?? const {},
    ),
  );

  final String holdId;
  final HandGripConfiguration leftHand;
  final HandGripConfiguration rightHand;

  HoldAssignment copyWith({
    HandGripConfiguration? leftHand,
    HandGripConfiguration? rightHand,
  }) => HoldAssignment(
    holdId: holdId,
    leftHand: leftHand ?? this.leftHand,
    rightHand: rightHand ?? this.rightHand,
  );

  Map<String, Object?> toJson() => {
    'holdId': holdId,
    'leftHand': leftHand.toJson(),
    'rightHand': rightHand.toJson(),
  };
}

class WorkoutExercise {
  const WorkoutExercise({
    required this.id,
    required this.name,
    required this.description,
    required this.holdIds,
    this.holdIdsBySet,
    this.holdAssignments = const [],
    required this.sets,
    required this.reps,
    required this.hangSeconds,
    required this.restSeconds,
    required this.setRestSeconds,
    this.videoId,
    this.gripType,
    this.loadKg,
    this.gripTypeBySet,
    this.loadKgBySet,
  });

  factory WorkoutExercise.fromJson(Map<String, Object?> json) =>
      WorkoutExercise(
        id: json['id']! as String,
        name: json['name']! as String,
        description: json['description']! as String,
        holdIds: (json['holdIds']! as List<Object?>).cast<String>(),
        holdIdsBySet: (json['holdIdsBySet'] as List<Object?>?)
            ?.map((set) => (set! as List<Object?>).cast<String>())
            .toList(),
        holdAssignments:
            (json['holdAssignments'] as List<Object?>?)
                ?.map(
                  (item) =>
                      HoldAssignment.fromJson(item! as Map<String, Object?>),
                )
                .toList() ??
            const [],
        sets: json['sets']! as int,
        reps: json['reps']! as int,
        hangSeconds: json['hangSeconds']! as int,
        restSeconds: json['restSeconds']! as int,
        setRestSeconds: json['setRestSeconds']! as int,
        videoId: json['videoId'] as String?,
        gripType: json['gripType'] as String?,
        loadKg: (json['loadKg'] as num?)?.toDouble(),
        gripTypeBySet: (json['gripTypeBySet'] as List<Object?>?)
            ?.map((value) => value as String?)
            .toList(),
        loadKgBySet: (json['loadKgBySet'] as List<Object?>?)
            ?.map((value) => (value as num?)?.toDouble())
            .toList(),
      );

  final String id;
  final String name;
  final String description;

  /// Legacy/default holds used by older plans and as a fallback.
  final List<String> holdIds;

  /// Optional one-based series-specific hold selection.
  final List<List<String>>? holdIdsBySet;

  /// Per-hold, independent left/right hand and finger configuration.
  final List<HoldAssignment> holdAssignments;

  List<String> holdsForSet(int setNumber) {
    final selections = holdIdsBySet;
    if (selections == null || selections.isEmpty) return holdIds;
    final index = setNumber - 1;
    if (index < 0 || index >= selections.length) return holdIds;
    return selections[index];
  }

  HoldAssignment? assignmentForHold(String holdId) {
    for (final assignment in holdAssignments) {
      if (assignment.holdId == holdId) return assignment;
    }
    return null;
  }

  List<String> get allHoldIds {
    final ids = <String>{...holdIds};
    final selections = holdIdsBySet;
    if (selections != null) {
      for (final setHolds in selections) {
        ids.addAll(setHolds);
      }
    }
    return ids.toList();
  }

  final int sets;
  final int reps;
  final int hangSeconds;
  final int restSeconds;
  final int setRestSeconds;

  /// Legacy optional media reference retained for local-cache compatibility.
  final String? videoId;
  final String? gripType;
  final double? loadKg;
  final List<String?>? gripTypeBySet;
  final List<double?>? loadKgBySet;

  String? gripTypeForSet(int setNumber) {
    final values = gripTypeBySet;
    final index = setNumber - 1;
    if (values == null || index < 0 || index >= values.length) return gripType;
    return values[index] ?? gripType;
  }

  double? loadForSet(int setNumber) {
    final values = loadKgBySet;
    final index = setNumber - 1;
    if (values == null || index < 0 || index >= values.length) return loadKg;
    return values[index];
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'holdIds': holdIds,
    'holdIdsBySet': holdIdsBySet,
    'holdAssignments': holdAssignments.map((item) => item.toJson()).toList(),
    'sets': sets,
    'reps': reps,
    'hangSeconds': hangSeconds,
    'restSeconds': restSeconds,
    'setRestSeconds': setRestSeconds,
    'videoId': videoId,
    'gripType': gripType,
    'loadKg': loadKg,
    'gripTypeBySet': gripTypeBySet,
    'loadKgBySet': loadKgBySet,
  };
}

class WorkoutTemplate {
  const WorkoutTemplate({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.description,
    required this.level,
    required this.goal,
    required this.boardId,
    required this.exercises,
    required this.warmupSeconds,
    required this.isSystem,
    required this.createdAt,
    this.serverId,
    this.serverVersion,
    this.activeServerVersion,
    this.ownerId,
    this.hangboardVersion = 1,
    this.hasVideo = false,
    this.apiSets,
  });

  factory WorkoutTemplate.fromJson(Map<String, Object?> json) =>
      WorkoutTemplate(
        id: json['id']! as String,
        name: json['name']! as String,
        subtitle: json['subtitle']! as String,
        description: json['description']! as String,
        level: WorkoutLevel.values.byName(json['level']! as String),
        goal: json['goal']! as String,
        boardId: json['boardId']! as String,
        exercises: (json['exercises']! as List<Object?>)
            .map(
              (exercise) =>
                  WorkoutExercise.fromJson(exercise! as Map<String, Object?>),
            )
            .toList(),
        warmupSeconds: json['warmupSeconds']! as int,
        isSystem: json['isSystem']! as bool,
        createdAt: DateTime.parse(json['createdAt']! as String),
        serverId: json['serverId'] as String?,
        serverVersion: json['serverVersion'] as int?,
        activeServerVersion: json['activeServerVersion'] as int?,
        ownerId: json['ownerId'] as String?,
        hangboardVersion: json['hangboardVersion'] as int? ?? 1,
        hasVideo: json['hasVideo'] as bool? ?? false,
        apiSets: (json['apiSets'] as List<Object?>?)
            ?.map(
              (item) => WorkoutSetData.fromJson(item! as Map<String, Object?>),
            )
            .toList(),
      );

  final String id;
  final String name;
  final String subtitle;
  final String description;
  final WorkoutLevel level;
  final String goal;
  final String boardId;
  final List<WorkoutExercise> exercises;
  final int warmupSeconds;
  final bool isSystem;
  final DateTime createdAt;

  /// Backend identity; null for an offline-only local template.
  final String? serverId;
  final int? serverVersion;
  final int? activeServerVersion;
  final String? ownerId;
  final int hangboardVersion;
  final bool hasVideo;

  /// Exact immutable backend representation, retained when downloading a plan.
  final List<WorkoutSetData>? apiSets;

  WorkoutTemplate copyWith({
    String? id,
    String? name,
    String? subtitle,
    String? description,
    WorkoutLevel? level,
    String? goal,
    String? boardId,
    List<WorkoutExercise>? exercises,
    int? warmupSeconds,
    bool? isSystem,
    DateTime? createdAt,
    String? serverId,
    int? serverVersion,
    int? activeServerVersion,
    String? ownerId,
    int? hangboardVersion,
    bool? hasVideo,
    List<WorkoutSetData>? apiSets,
    bool clearApiSets = false,
  }) => WorkoutTemplate(
    id: id ?? this.id,
    name: name ?? this.name,
    subtitle: subtitle ?? this.subtitle,
    description: description ?? this.description,
    level: level ?? this.level,
    goal: goal ?? this.goal,
    boardId: boardId ?? this.boardId,
    exercises: exercises ?? this.exercises,
    warmupSeconds: warmupSeconds ?? this.warmupSeconds,
    isSystem: isSystem ?? this.isSystem,
    createdAt: createdAt ?? this.createdAt,
    serverId: serverId ?? this.serverId,
    serverVersion: serverVersion ?? this.serverVersion,
    activeServerVersion: activeServerVersion ?? this.activeServerVersion,
    ownerId: ownerId ?? this.ownerId,
    hangboardVersion: hangboardVersion ?? this.hangboardVersion,
    hasVideo: hasVideo ?? this.hasVideo,
    apiSets: clearApiSets ? null : (apiSets ?? this.apiSets),
  );

  int get exerciseCount => exercises.length;

  int get estimatedMinutes {
    final activeSeconds = exercises.fold<int>(0, (total, exercise) {
      final hangs = exercise.sets * exercise.reps * exercise.hangSeconds;
      final repRests =
          exercise.sets *
          (exercise.reps > 1 ? exercise.reps - 1 : 0) *
          exercise.restSeconds;
      final setRests =
          (exercise.sets > 1 ? exercise.sets - 1 : 0) * exercise.setRestSeconds;
      return total + hangs + repRests + setRests;
    });
    final exerciseRestSeconds = exercises
        .take(exercises.isEmpty ? 0 : exercises.length - 1)
        .fold<int>(0, (total, exercise) => total + exercise.setRestSeconds);
    return ((activeSeconds + warmupSeconds + exerciseRestSeconds) / 60).ceil();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'subtitle': subtitle,
    'description': description,
    'level': level.name,
    'goal': goal,
    'boardId': boardId,
    'exercises': exercises.map((exercise) => exercise.toJson()).toList(),
    'warmupSeconds': warmupSeconds,
    'isSystem': isSystem,
    'createdAt': createdAt.toIso8601String(),
    'serverId': serverId,
    'serverVersion': serverVersion,
    'activeServerVersion': activeServerVersion,
    'ownerId': ownerId,
    'hangboardVersion': hangboardVersion,
    'hasVideo': hasVideo,
    'apiSets': apiSets?.map((item) => item.toJson()).toList(),
  };
}

class WorkoutGripData {
  const WorkoutGripData({
    required this.hand,
    required this.holdId,
    required this.fingers,
  });

  factory WorkoutGripData.fromJson(Map<String, Object?> json) =>
      WorkoutGripData(
        hand: json['hand']! as String,
        holdId: json['hold_id']! as String,
        fingers: (json['fingers']! as List<Object?>).cast<String>(),
      );

  final String hand;
  final String holdId;
  final List<String> fingers;

  Map<String, Object?> toJson() => {
    'hand': hand,
    'hold_id': holdId,
    'fingers': fingers,
  };
}

class WorkoutSetData {
  const WorkoutSetData({
    required this.repetitions,
    required this.hangDurationSeconds,
    required this.restBetweenRepetitionsSeconds,
    required this.restAfterSetSeconds,
    required this.grips,
  });

  factory WorkoutSetData.fromJson(Map<String, Object?> json) => WorkoutSetData(
    repetitions: json['repetitions']! as int,
    hangDurationSeconds: json['hang_duration_seconds']! as int,
    restBetweenRepetitionsSeconds:
        json['rest_between_repetitions_seconds']! as int,
    restAfterSetSeconds: json['rest_after_set_seconds']! as int,
    grips: (json['grips']! as List<Object?>)
        .map((item) => WorkoutGripData.fromJson(item! as Map<String, Object?>))
        .toList(),
  );

  final int repetitions;
  final int hangDurationSeconds;
  final int restBetweenRepetitionsSeconds;
  final int restAfterSetSeconds;
  final List<WorkoutGripData> grips;

  Map<String, Object?> toJson() => {
    'repetitions': repetitions,
    'hang_duration_seconds': hangDurationSeconds,
    'rest_between_repetitions_seconds': restBetweenRepetitionsSeconds,
    'rest_after_set_seconds': restAfterSetSeconds,
    'grips': grips.map((item) => item.toJson()).toList(),
  };
}

class WorkoutExecution {
  const WorkoutExecution({
    required this.id,
    required this.workoutLocalId,
    required this.workoutVersion,
    required this.performedAt,
    this.serverExecutionId,
    this.isSynced = false,
  });

  factory WorkoutExecution.fromJson(Map<String, Object?> json) =>
      WorkoutExecution(
        id: json['id']! as String,
        workoutLocalId: json['workoutLocalId']! as String,
        workoutVersion: json['workoutVersion']! as int,
        performedAt: DateTime.parse(json['performedAt']! as String),
        serverExecutionId: json['serverExecutionId'] as String?,
        isSynced: json['isSynced'] as bool? ?? false,
      );

  final String id;
  final String workoutLocalId;
  final int workoutVersion;
  final DateTime performedAt;
  final String? serverExecutionId;
  final bool isSynced;

  WorkoutExecution copyWith({
    String? serverExecutionId,
    int? workoutVersion,
    bool? isSynced,
  }) => WorkoutExecution(
    id: id,
    workoutLocalId: workoutLocalId,
    workoutVersion: workoutVersion ?? this.workoutVersion,
    performedAt: performedAt,
    serverExecutionId: serverExecutionId ?? this.serverExecutionId,
    isSynced: isSynced ?? this.isSynced,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'workoutLocalId': workoutLocalId,
    'workoutVersion': workoutVersion,
    'performedAt': performedAt.toIso8601String(),
    'serverExecutionId': serverExecutionId,
    'isSynced': isSynced,
  };
}

class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.templateId,
    required this.boardId,
    required this.startedAt,
    required this.updatedAt,
    required this.exerciseIndex,
    required this.setNumber,
    required this.repNumber,
    required this.phase,
    required this.isPaused,
    this.phaseEndsAt,
    this.pausedRemainingSeconds,
    this.completedAt,
    this.status = 'active',
  });

  factory WorkoutSession.fromJson(Map<String, Object?> json) => WorkoutSession(
    id: json['id']! as String,
    templateId: json['templateId']! as String,
    boardId: json['boardId']! as String,
    startedAt: DateTime.parse(json['startedAt']! as String),
    updatedAt: DateTime.parse(json['updatedAt']! as String),
    exerciseIndex: json['exerciseIndex']! as int,
    setNumber: json['setNumber']! as int,
    repNumber: json['repNumber']! as int,
    phase: WorkoutPhase.values.byName(json['phase']! as String),
    isPaused: json['isPaused']! as bool,
    phaseEndsAt: json['phaseEndsAt'] == null
        ? null
        : DateTime.parse(json['phaseEndsAt']! as String),
    pausedRemainingSeconds: json['pausedRemainingSeconds'] as int?,
    completedAt: json['completedAt'] == null
        ? null
        : DateTime.parse(json['completedAt']! as String),
    status: json['status']! as String,
  );

  final String id;
  final String templateId;
  final String boardId;
  final DateTime startedAt;
  final DateTime updatedAt;
  final int exerciseIndex;
  final int setNumber;
  final int repNumber;
  final WorkoutPhase phase;
  final bool isPaused;
  final DateTime? phaseEndsAt;
  final int? pausedRemainingSeconds;
  final DateTime? completedAt;
  final String status;

  WorkoutSession copyWith({
    DateTime? updatedAt,
    int? exerciseIndex,
    int? setNumber,
    int? repNumber,
    WorkoutPhase? phase,
    bool? isPaused,
    Object? phaseEndsAt = _notSet,
    Object? pausedRemainingSeconds = _notSet,
    Object? completedAt = _notSet,
    String? status,
  }) => WorkoutSession(
    id: id,
    templateId: templateId,
    boardId: boardId,
    startedAt: startedAt,
    updatedAt: updatedAt ?? this.updatedAt,
    exerciseIndex: exerciseIndex ?? this.exerciseIndex,
    setNumber: setNumber ?? this.setNumber,
    repNumber: repNumber ?? this.repNumber,
    phase: phase ?? this.phase,
    isPaused: isPaused ?? this.isPaused,
    phaseEndsAt: identical(phaseEndsAt, _notSet)
        ? this.phaseEndsAt
        : phaseEndsAt as DateTime?,
    pausedRemainingSeconds: identical(pausedRemainingSeconds, _notSet)
        ? this.pausedRemainingSeconds
        : pausedRemainingSeconds as int?,
    completedAt: identical(completedAt, _notSet)
        ? this.completedAt
        : completedAt as DateTime?,
    status: status ?? this.status,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'templateId': templateId,
    'boardId': boardId,
    'startedAt': startedAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'exerciseIndex': exerciseIndex,
    'setNumber': setNumber,
    'repNumber': repNumber,
    'phase': phase.name,
    'isPaused': isPaused,
    'phaseEndsAt': phaseEndsAt?.toIso8601String(),
    'pausedRemainingSeconds': pausedRemainingSeconds,
    'completedAt': completedAt?.toIso8601String(),
    'status': status,
  };
}

const Object _notSet = Object();
