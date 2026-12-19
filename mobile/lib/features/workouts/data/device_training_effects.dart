import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../domain/training_effects.dart';

/// Plays bundled clips, holds a wake lock and vibrates through the platform.
class DeviceTrainingEffects implements TrainingEffects {
  final _players = <TrainingCue, AudioPlayer>{};
  bool _awake = false;
  bool _disposed = false;

  @override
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

  /// Replays a loaded clip without awaiting platform I/O in the timer.
  @override
  void play(TrainingCue cue) {
    final player = _players[cue];
    if (player != null && !_disposed) unawaited(_attempt(player.resume));
  }

  @override
  void keepAwake(bool enabled) {
    if (_awake == enabled) return;
    _awake = enabled;
    unawaited(_attempt(() => WakelockPlus.toggle(enable: enabled)));
  }

  @override
  void vibrate({required bool strong}) => unawaited(
    _attempt(strong ? HapticFeedback.heavyImpact : HapticFeedback.mediumImpact),
  );

  /// Releases the screen and every loaded clip.
  void dispose() {
    keepAwake(false);
    _disposed = true;
    for (final player in _players.values) {
      unawaited(_attempt(player.dispose));
    }
  }

  Future<void> _attempt(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      debugPrint('Training effect unavailable: ${error.runtimeType}');
    }
  }
}
