import 'hold_assignment.dart';
import 'workout.dart';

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

/// A private copy of [template] with fresh IDs and no server identity.
WorkoutTemplate duplicateWorkout(
  WorkoutTemplate template, {
  required String Function() newId,
  required DateTime now,
}) => WorkoutTemplate(
  id: newId(),
  name: '${template.name} – kopia',
  subtitle: 'Kopia własna',
  description: template.description,
  level: template.level,
  goal: template.goal,
  boardId: template.boardId,
  exercises: [
    for (final exercise in template.exercises) exercise.copyWith(id: newId()),
  ],
  warmupSeconds: template.warmupSeconds,
  isSystem: false,
  createdAt: now,
  // The copy still targets the board version its holds were chosen on.
  hangboardVersion: template.hangboardVersion,
);
