import 'package:uuid/uuid.dart';

import 'models.dart';

const _uuid = Uuid();
final DateTime _seedDate = DateTime.utc(2026, 11, 13);
const _defaultHangboardFingers = [
  ClimbingFinger.indexFinger,
  ClimbingFinger.middle,
  ClimbingFinger.ring,
  ClimbingFinger.little,
];

final List<WorkoutTemplate> initialWorkouts = [
  WorkoutTemplate(
    id: 'starter-adaptation',
    name: 'Adaptacja – pierwsze kroki',
    subtitle: 'Spokojne wejście w trening',
    description: 'Lekki protokół zapoznający z pracą na chwytotablicy. Dobierz wygodny chwyt i w razie potrzeby odciąż ciało, podpierając stopy.',
    level: WorkoutLevel.beginner,
    goal: 'Adaptacja i technika',
    boardId: 'beastmaker-1000',
    warmupSeconds: 300,
    isSystem: true,
    createdAt: _seedDate,
    exercises: [
      const WorkoutExercise(
        id: 'adaptation-open-hand',
        name: 'Spokojny zwis – otwarty chwyt',
        description: 'Użyj wygodnych, większych chwytów. Utrzymuj barki aktywne, nie dopuszczaj do bólu.',
        holdIds: ['bm1000_top_left', 'bm1000_top_right'],
        holdAssignments: [
          HoldAssignment(
            holdId: 'bm1000_top_left',
            leftHand: HandGripConfiguration(fingers: _defaultHangboardFingers),
            rightHand: HandGripConfiguration(enabled: false),
          ),
          HoldAssignment(
            holdId: 'bm1000_top_right',
            leftHand: HandGripConfiguration(enabled: false),
            rightHand: HandGripConfiguration(fingers: _defaultHangboardFingers),
          ),
        ],
        gripType: 'open_hand',
        sets: 2,
        reps: 4,
        hangSeconds: 5,
        restSeconds: 10,
        setRestSeconds: 180,
      ),
    ],
  ),
  WorkoutTemplate(
    id: 'repeaters-7-3',
    name: 'Repeaters 7:3',
    subtitle: 'Wytrzymałość siłowa',
    description: 'Powtarzane krótkie zwisy z krótkim odpoczynkiem. Trudność dobierz tak, aby zachować kontrolę i technikę przez całą serię.',
    level: WorkoutLevel.intermediate,
    goal: 'Wytrzymałość siłowa',
    boardId: 'beastmaker-1000',
    warmupSeconds: 300,
    isSystem: true,
    createdAt: _seedDate,
    exercises: [
      const WorkoutExercise(
        id: 'repeaters-edge',
        name: 'Repeaters – krawądka',
        description: '7 sekund zwisu, 3 sekundy odpoczynku. Dobierz rozmiar chwytu i odciążenie do swoich możliwości.',
        holdIds: ['bm1000_upper_left', 'bm1000_upper_right'],
        holdAssignments: [
          HoldAssignment(
            holdId: 'bm1000_upper_left',
            leftHand: HandGripConfiguration(fingers: _defaultHangboardFingers),
            rightHand: HandGripConfiguration(enabled: false),
          ),
          HoldAssignment(
            holdId: 'bm1000_upper_right',
            leftHand: HandGripConfiguration(enabled: false),
            rightHand: HandGripConfiguration(fingers: _defaultHangboardFingers),
          ),
        ],
        gripType: 'half_crimp',
        sets: 3,
        reps: 6,
        hangSeconds: 7,
        restSeconds: 3,
        setRestSeconds: 180,
      ),
    ],
  ),
  WorkoutTemplate(
    id: 'max-hangs',
    name: 'Max Hangs',
    subtitle: 'Siła maksymalna palców',
    description: 'Zaawansowany protokół krótkich, intensywnych zwisów. Wykonuj wyłącznie po odpowiednim przygotowaniu i z kontrolowanym obciążeniem.',
    level: WorkoutLevel.advanced,
    goal: 'Siła maksymalna',
    boardId: 'beastmaker-2000',
    warmupSeconds: 600,
    isSystem: true,
    createdAt: _seedDate,
    exercises: [
      const WorkoutExercise(
        id: 'max-hangs-edge',
        name: 'Zwis maksymalny – krawądka',
        description: 'Utrzymaj mocne, kontrolowane napięcie przez 7 sekund. Nie trenuj do utraty chwytu.',
        holdIds: ['bm2000_top_left', 'bm2000_top_right'],
        holdAssignments: [
          HoldAssignment(
            holdId: 'bm2000_top_left',
            leftHand: HandGripConfiguration(fingers: _defaultHangboardFingers),
            rightHand: HandGripConfiguration(enabled: false),
          ),
          HoldAssignment(
            holdId: 'bm2000_top_right',
            leftHand: HandGripConfiguration(enabled: false),
            rightHand: HandGripConfiguration(fingers: _defaultHangboardFingers),
          ),
        ],
        gripType: 'half_crimp',
        sets: 5,
        reps: 1,
        hangSeconds: 7,
        restSeconds: 0,
        setRestSeconds: 180,
      ),
    ],
  ),
];

WorkoutTemplate createUserWorkout({
  required String name,
  required String description,
  required WorkoutLevel level,
  required String boardId,
  required int sets,
  required int reps,
  required int hangSeconds,
  required int restSeconds,
  required int setRestSeconds,
  required List<String> holdIds,
  List<List<String>>? holdIdsBySet,
  List<HoldAssignment>? holdAssignments,
  String? gripType,
  double? loadKg,
  List<String?>? gripTypeBySet,
  List<double?>? loadKgBySet,
}) {
  return WorkoutTemplate(
    id: _uuid.v4(),
    name: name,
    subtitle: 'Własny plan treningowy',
    description: description,
    level: level,
    goal: 'Własny cel treningowy',
    boardId: boardId,
    warmupSeconds: 300,
    isSystem: false,
    createdAt: DateTime.now(),
    exercises: [
      WorkoutExercise(
        id: _uuid.v4(),
        name: 'Ćwiczenie główne',
        description: description,
        holdIds: holdIds,
        holdIdsBySet: holdIdsBySet
            ?.map((setHolds) => List<String>.from(setHolds))
            .toList(),
        holdAssignments: holdAssignments ?? const [],
        sets: sets,
        reps: reps,
        hangSeconds: hangSeconds,
        restSeconds: restSeconds,
        setRestSeconds: setRestSeconds,
        gripType: gripType,
        loadKg: loadKg,
        gripTypeBySet: gripTypeBySet,
        loadKgBySet: loadKgBySet,
      ),
    ],
  );
}

WorkoutTemplate duplicateWorkout(WorkoutTemplate template) {
  return WorkoutTemplate(
    id: _uuid.v4(),
    name: '${template.name} – kopia',
    subtitle: 'Kopia własna',
    description: template.description,
    level: template.level,
    goal: template.goal,
    boardId: template.boardId,
    exercises: template.exercises
        .map(
          (exercise) => WorkoutExercise(
            id: _uuid.v4(),
            name: exercise.name,
            description: exercise.description,
            holdIds: List<String>.from(exercise.holdIds),
            holdIdsBySet: exercise.holdIdsBySet
                ?.map((setHolds) => List<String>.from(setHolds))
                .toList(),
            holdAssignments: exercise.holdAssignments
                .map(
                  (assignment) => assignment.copyWith(
                    leftHand: assignment.leftHand.copyWith(
                      fingers: List<ClimbingFinger>.from(
                        assignment.leftHand.fingers,
                      ),
                    ),
                    rightHand: assignment.rightHand.copyWith(
                      fingers: List<ClimbingFinger>.from(
                        assignment.rightHand.fingers,
                      ),
                    ),
                  ),
                )
                .toList(),
            sets: exercise.sets,
            reps: exercise.reps,
            hangSeconds: exercise.hangSeconds,
            restSeconds: exercise.restSeconds,
            setRestSeconds: exercise.setRestSeconds,
            videoId: exercise.videoId,
            gripType: exercise.gripType,
            loadKg: exercise.loadKg,
            gripTypeBySet: exercise.gripTypeBySet == null
                ? null
                : List<String?>.from(exercise.gripTypeBySet!),
            loadKgBySet: exercise.loadKgBySet == null
                ? null
                : List<double?>.from(exercise.loadKgBySet!),
          ),
        )
        .toList(),
    warmupSeconds: template.warmupSeconds,
    isSystem: false,
    createdAt: DateTime.now(),
  );
}
