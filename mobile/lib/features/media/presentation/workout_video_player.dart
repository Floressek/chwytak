import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../application/video_providers.dart';

/// Plays the short-lived URL issued by the existing private Cloudflare R2 API.
/// Video bytes are fetched by the native network player and are never copied
/// into the app's local database or a persistent media file.
class WorkoutVideoPlayer extends ConsumerStatefulWidget {
  const WorkoutVideoPlayer({
    required this.workoutId,
    required this.version,
    this.title = 'Nagranie treningu',
    super.key,
  });

  final String workoutId;
  final int version;
  final String title;

  @override
  ConsumerState<WorkoutVideoPlayer> createState() => _WorkoutVideoPlayerState();
}

class _WorkoutVideoPlayerState extends ConsumerState<WorkoutVideoPlayer> {
  VideoPlayerController? _controller;
  String? _error;
  bool _loading = true;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadVideo();
  }

  @override
  void didUpdateWidget(covariant WorkoutVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workoutId != widget.workoutId ||
        oldWidget.version != widget.version) {
      _loadVideo();
    }
  }

  Future<void> _loadVideo() async {
    final generation = ++_loadGeneration;
    final previous = _controller;
    _controller = null;
    await previous?.dispose();
    if (!mounted || generation != _loadGeneration) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    VideoPlayerController? loadingController;
    try {
      final uri = await ref
          .read(videoGatewayProvider)
          .getPlaybackUri(widget.workoutId, widget.version);
      loadingController = VideoPlayerController.networkUrl(uri);
      _controller = loadingController;
      await loadingController.initialize();
      if (!mounted || generation != _loadGeneration) {
        await loadingController.dispose();
        return;
      }
      await loadingController.setLooping(false);
      setState(() => _loading = false);
    } catch (error) {
      await loadingController?.dispose();
      if (identical(_controller, loadingController)) _controller = null;
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = _friendlyError(error);
      });
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('Brak połączenia') || text.contains('connection')) {
      return 'Odtwarzanie wymaga połączenia z internetem.';
    }
    if (text.contains('401') || text.contains('zalogowanie')) {
      return 'Zaloguj się, aby pobrać tymczasowy adres nagrania.';
    }
    return 'Nie udało się pobrać adresu lub uruchomić nagrania.';
  }

  @override
  void dispose() {
    _loadGeneration++;
    final controller = _controller;
    _controller = null;
    if (controller != null) controller.dispose();
    super.dispose();
  }

  Future<void> _toggle(VideoPlayerController controller) async {
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
  }

  Future<void> _seek(VideoPlayerController controller, int seconds) async {
    final target = controller.value.position + Duration(seconds: seconds);
    final duration = controller.value.duration;
    final bounded = target < Duration.zero
        ? Duration.zero
        : (target > duration ? duration : target);
    await controller.seekTo(bounded);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            if (_loading)
              const AspectRatio(
                aspectRatio: 16 / 9,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null || controller == null)
              _PlaybackError(
                message: _error ?? 'Nie udało się uruchomić filmu.',
              )
            else
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (context, value, child) {
                  if (value.hasError) {
                    return _PlaybackError(
                      message:
                          value.errorDescription ??
                          'Błąd odtwarzania nagrania.',
                    );
                  }
                  if (!value.isInitialized) {
                    return const AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  return Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: AspectRatio(
                          aspectRatio: value.aspectRatio > 0
                              ? value.aspectRatio
                              : 16 / 9,
                          child: VideoPlayer(controller),
                        ),
                      ),
                      VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: 'Cofnij 10 sekund',
                            onPressed: () => _seek(controller, -10),
                            icon: const Icon(Icons.replay_10_rounded),
                          ),
                          IconButton.filledTonal(
                            tooltip: value.isPlaying ? 'Pauza' : 'Odtwórz',
                            onPressed: () => _toggle(controller),
                            icon: Icon(
                              value.isPlaying ? Icons.pause : Icons.play_arrow,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Przewiń 10 sekund',
                            onPressed: () => _seek(controller, 10),
                            icon: const Icon(Icons.forward_10_rounded),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${_format(value.position)} / ${_format(value.duration)}',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            const SizedBox(height: 5),
            Text(
              'Nagranie jest odtwarzane bezpośrednio z podpisanego URL Cloudflare R2. Nie jest zapisywane jako plik offline.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  String _format(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = duration.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
}

class _PlaybackError extends StatelessWidget {
  const _PlaybackError({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      children: [
        const Icon(Icons.play_disabled_rounded, size: 30),
        const SizedBox(height: 8),
        Text(
          'Nie można odtworzyć nagrania',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}
