import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../domain/models.dart';
import '../domain/workout_engine.dart';

enum TrainingCue { tick, hang, release }

/// Called once per changed second or phase. Release takes priority on short rests.
TrainingCue? trainingCue(
  WorkoutPhase phase,
  int remaining, {
  required bool entering,
}) {
  if (entering) {
    if (phase == WorkoutPhase.hang) return TrainingCue.hang;
    if (phase == WorkoutPhase.completed || phase.isRest) {
      return TrainingCue.release;
    }
  }
  if ((phase == WorkoutPhase.warmup || phase.isRest) &&
      remaining >= 1 &&
      remaining <= 3) {
    return TrainingCue.tick;
  }
  return null;
}

final trainingSignalsProvider = Provider.autoDispose((ref) {
  final signals = TrainingSignals();
  ref.onDispose(signals.dispose);
  return signals;
});

/// Best-effort native effects. A missing audio device must never stall the clock.
class TrainingSignals {
  final _players = <TrainingCue, AudioPlayer>{};
  bool _awake = false;
  bool _disposed = false;

  /// Load each clip once so phase changes do not need file I/O.
  void prepare() {
    if (_players.isNotEmpty || _disposed) return;
    for (final cue in TrainingCue.values) {
      unawaited(
        _attempt(() async {
          final player = AudioPlayer();
          _players[cue] = player;
          await player.setReleaseMode(ReleaseMode.stop);
          if (!_disposed) {
            await player.setSource(AssetSource('audio/${cue.name}.wav'));
          }
        }),
      );
    }
  }

  /// Replay a short local clip without awaiting platform I/O in the timer.
  void play(TrainingCue cue) {
    final player = _players[cue];
    if (player != null && !_disposed) unawaited(_attempt(player.resume));
  }

  /// Keep the display on only while a workout is running in the foreground.
  void keepAwake(bool enabled) {
    if (_awake == enabled) return;
    _awake = enabled;
    unawaited(_attempt(() => WakelockPlus.toggle(enable: enabled)));
  }

  /// Release the screen and all cached clips when leaving the runner.
  void dispose() {
    _disposed = true;
    keepAwake(false);
    for (final player in _players.values) {
      unawaited(_attempt(player.dispose));
    }
  }

  Future<void> _attempt(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      debugPrint('Training signal unavailable: ${error.runtimeType}');
    }
  }
}
