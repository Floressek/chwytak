/// Route patterns registered in the router and the paths screens navigate to.
/// Builders keep every navigation call in step with the registered patterns.
class AppRoutes {
  const AppRoutes._();

  /// Path parameter that carries a board or workout identifier.
  static const idParam = 'id';

  static const home = '/';
  static const workouts = '/workouts';
  static const boards = '/boards';
  static const progress = '/progress';
  static const profile = '/profile';
  static const newWorkout = '$workouts/new';

  static const boardDetail = '$boards/:$idParam';
  static const workoutDetail = '$workouts/:$idParam';
  static const workoutEdit = '$workoutDetail/edit';
  static const workoutRun = '$workoutDetail/run';

  static String board(String id) => '$boards/$id';
  static String workout(String id) => '$workouts/$id';
  static String editWorkout(String id) => '${workout(id)}/edit';
  static String runWorkout(String id) => '${workout(id)}/run';
}
