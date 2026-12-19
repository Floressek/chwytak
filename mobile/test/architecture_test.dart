import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Imports that break a layer rule today, as `rule: source -> target`. Each
// refactoring step removes entries; the test fails when an entry is obsolete.
const _knownViolations = <String>{
  // Removed by the data-layer step (repositories and sync handlers).
  'core imports outer code: core/database/app_database.dart -> features/boards/domain/board_catalog.dart',
  'core imports outer code: core/database/app_database.dart -> features/boards/domain/board.dart',
  'core imports outer code: core/database/app_database.dart -> features/history/domain/workout_execution.dart',
  'core imports outer code: core/database/app_database.dart -> features/workouts/domain/workout.dart',
  'core imports outer code: core/database/app_database.dart -> features/workouts/domain/workout_session.dart',
  'core imports outer code: core/database/app_database.dart -> features/workouts/domain/workout_catalog.dart',
  'core imports outer code: core/sync/sync_coordinator.dart -> features/workouts/data/workout_api_mapper.dart',
  'core imports outer code: core/sync/sync_coordinator.dart -> features/workouts/domain/workout.dart',
  // Removed by the per-feature controllers step.
  'feature imports app: features/boards/presentation/board_detail_screen.dart -> app/providers.dart',
  'feature imports app: features/boards/presentation/boards_screen.dart -> app/providers.dart',
  'feature imports app: features/history/presentation/history_screen.dart -> app/providers.dart',
  'feature imports app: features/home/presentation/home_screen.dart -> app/providers.dart',
  'feature imports app: features/media/workout_video_player.dart -> app/providers.dart',
  'feature imports app: features/profile/presentation/profile_screen.dart -> app/providers.dart',
  'feature imports app: features/workouts/presentation/favorite_button.dart -> app/providers.dart',
  'feature imports app: features/workouts/presentation/workout_detail_screen.dart -> app/providers.dart',
  'feature imports app: features/workouts/presentation/workout_editor_screen.dart -> app/providers.dart',
  'feature imports app: features/workouts/presentation/workout_list_screen.dart -> app/providers.dart',
  'feature imports app: features/workouts/presentation/workout_runner_screen.dart -> app/providers.dart',
  'ui imports storage or http: features/profile/presentation/profile_screen.dart -> core/network/backend_health_service.dart',
  'ui imports storage or http: features/workouts/presentation/workout_runner_screen.dart -> core/database/app_database.dart',
};

// Domain code stays pure: no UI, state, storage, HTTP or ID generation.
const _domainBannedPackages = [
  'package:flutter/',
  'package:flutter_riverpod/',
  'package:riverpod/',
  'package:material_ui/',
  'package:drift/',
  'package:drift_flutter/',
  'package:dio/',
  'package:uuid/',
];

void main() {
  final imports = _collectImports(Directory('lib'));

  test('scanner reads the application sources', () {
    expect(imports.keys, contains('main.dart'));
    expect(imports['main.dart'], contains('app/chwytak_app.dart'));
  });

  test('layer rules hold apart from the known violations', () {
    final violations = <String>{
      for (final MapEntry(key: source, value: targets) in imports.entries)
        for (final target in targets)
          if (_brokenRule(source, target) case final rule?)
            '$rule: $source -> $target',
    };
    expect(
      violations.difference(_knownViolations),
      isEmpty,
      reason: 'New imports break the layer rules in docs/architecture-decisions.md.',
    );
    expect(
      _knownViolations.difference(violations),
      isEmpty,
      reason: 'These violations are fixed; remove them from _knownViolations.',
    );
  });
}

String? _brokenRule(String source, String target) {
  final isPackage = target.startsWith('package:') || target.startsWith('dart:');
  if (source.startsWith('core/') &&
      (target.startsWith('features/') || target.startsWith('app/'))) {
    return 'core imports outer code';
  }
  if (_isDomain(source)) {
    if (_domainBannedPackages.any(target.startsWith)) {
      return 'domain imports a banned package';
    }
    if (!isPackage && !_isDomain(target)) {
      return 'domain imports an outer layer';
    }
  }
  if (_isUi(source) &&
      (target.startsWith('core/database/') ||
          target.startsWith('core/network/'))) {
    return 'ui imports storage or http';
  }
  if (source.startsWith('features/') && target.startsWith('app/')) {
    return 'feature imports app';
  }
  return null;
}

bool _isDomain(String path) => RegExp(r'^features/\w+/domain/').hasMatch(path);

bool _isUi(String path) =>
    RegExp(r'^features/\w+/(presentation|widgets)/').hasMatch(path);

/// Maps each source file, relative to `lib/`, to the files and packages it
/// imports or exports. Generated files are skipped.
Map<String, Set<String>> _collectImports(Directory lib) {
  final directive = RegExp(r"^(?:import|export)\s+'([^']+)'", multiLine: true);
  final result = <String, Set<String>>{};
  for (final file in lib.listSync(recursive: true).whereType<File>()) {
    final path = file.path.replaceAll(r'\', '/');
    if (!path.endsWith('.dart') ||
        path.endsWith('.g.dart') ||
        path.endsWith('.freezed.dart')) {
      continue;
    }
    final source = path.substring('lib/'.length);
    result[source] = {
      for (final match in directive.allMatches(file.readAsStringSync()))
        _resolve(source, match.group(1)!),
    };
  }
  return result;
}

String _resolve(String source, String uri) {
  const self = 'package:chwytak/';
  if (uri.startsWith(self)) return uri.substring(self.length);
  if (uri.startsWith('package:') || uri.startsWith('dart:')) return uri;
  final segments = source.split('/')..removeLast();
  for (final part in uri.split('/')) {
    if (part == '..') {
      segments.removeLast();
    } else if (part != '.') {
      segments.add(part);
    }
  }
  return segments.join('/');
}
