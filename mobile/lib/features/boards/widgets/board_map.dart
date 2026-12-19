import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../workouts/domain/models.dart';

/// Renders the latest published backend photo (when online) or the bundled
/// offline photo, with a transparent hit-target layer on top.
class BoardMap extends StatelessWidget {
  const BoardMap({
    required this.board,
    this.selectedHoldIds = const {},
    this.onHoldTap,
    this.compact = false,
    super.key,
  });

  final BoardDefinition board;
  final Set<String> selectedHoldIds;
  final ValueChanged<HoldDefinition>? onHoldTap;
  final bool compact;

  Rect _photoRect(Size size) {
    final imageAspect = board.photoAspectRatio;
    final availableAspect = size.width / size.height;
    late double width;
    late double height;

    if (availableAspect > imageAspect) {
      height = size.height;
      width = height * imageAspect;
    } else {
      width = size.width;
      height = width / imageAspect;
    }

    return Rect.fromLTWH(
      (size.width - width) / 2,
      (size.height - height) / 2,
      width,
      height,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: compact ? 2.4 : board.photoAspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final photoRect = _photoRect(size);
          return ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ColoredBox(
              color: Colors.white,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fromRect(
                    rect: photoRect,
                    child: _BoardPhoto(board: board),
                  ),
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: onHoldTap == null
                          ? null
                          : (details) {
                              final position = details.localPosition;
                              if (!photoRect.contains(position)) return;
                              final x =
                                  (position.dx - photoRect.left) /
                                  photoRect.width;
                              final y =
                                  (position.dy - photoRect.top) /
                                  photoRect.height;
                              for (final hold in board.holds.reversed) {
                                if (hold.contains(x, y)) {
                                  onHoldTap!(hold);
                                  return;
                                }
                              }
                            },
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(Object.hashAllUnordered(selectedHoldIds)),
                        tween: Tween(
                          begin: MediaQuery.disableAnimationsOf(context)
                              ? 1.0
                              : 0.0,
                          end: 1,
                        ),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, _) => CustomPaint(
                          painter: _HoldOverlayPainter(
                            emphasis: value,
                            interactive: onHoldTap != null,
                            board: board,
                            selectedHoldIds: Set<String>.unmodifiable(
                              selectedHoldIds,
                            ),
                            photoRect: photoRect,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BoardPhoto extends StatelessWidget {
  const _BoardPhoto({required this.board});
  final BoardDefinition board;

  @override
  Widget build(BuildContext context) {
    final remoteUrl = board.photoUrl;
    if (remoteUrl != null && remoteUrl.isNotEmpty) {
      return Image.network(
        remoteUrl,
        fit: BoxFit.fill,
        errorBuilder: (context, error, stackTrace) => _bundledFallback(),
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _bundledFallback(),
      );
    }
    return _bundledFallback();
  }

  Widget _bundledFallback() => board.photoAsset == null
      ? _PhotoUnavailable(boardName: board.name)
      : Image.asset(
          board.photoAsset!,
          fit: BoxFit.fill,
          errorBuilder: (context, error, stackTrace) =>
              _PhotoUnavailable(boardName: board.name),
        );
}

class _PhotoUnavailable extends StatelessWidget {
  const _PhotoUnavailable({required this.boardName});
  final String boardName;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Center(
      child: Icon(
        Icons.image_not_supported_outlined,
        semanticLabel: 'Brak zdjęcia $boardName',
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _HoldOverlayPainter extends CustomPainter {
  _HoldOverlayPainter({
    required this.board,
    required this.selectedHoldIds,
    required this.photoRect,
    required this.interactive,
    required this.emphasis,
  });

  final BoardDefinition board;
  final Set<String> selectedHoldIds;
  final Rect photoRect;
  final bool interactive;
  final double emphasis;

  @override
  void paint(Canvas canvas, Size size) {
    for (final hold in board.holds) {
      if (!interactive && !selectedHoldIds.contains(hold.id)) continue;
      final bounds = Rect.fromLTWH(
        photoRect.left + hold.left * photoRect.width,
        photoRect.top + hold.top * photoRect.height,
        hold.width * photoRect.width,
        hold.height * photoRect.height,
      );
      final selected = selectedHoldIds.contains(hold.id);
      final path = Path();
      final polygon = hold.polygon;
      if (polygon != null && polygon.length >= 3) {
        path.moveTo(
          photoRect.left + polygon.first.x * photoRect.width,
          photoRect.top + polygon.first.y * photoRect.height,
        );
        for (final point in polygon.skip(1)) {
          path.lineTo(
            photoRect.left + point.x * photoRect.width,
            photoRect.top + point.y * photoRect.height,
          );
        }
        path.close();
      } else {
        final radius = Radius.circular(
          hold.shape == HoldShape.edge || hold.shape == HoldShape.rail ? 7 : 12,
        );
        path.addRRect(RRect.fromRectAndRadius(bounds, radius));
      }

      if (selected) {
        canvas.drawPath(
          path,
          Paint()
            ..color = AppColors.accent.withValues(
              alpha: .65 + .3 * (1 - emphasis),
            ),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 3 : 1.5
          ..color = selected
              ? AppColors.selectedHoldOutline
              : AppColors.holdOutline,
      );
      if (selected) {
        canvas.drawCircle(
          bounds.topRight + const Offset(-5, 5),
          5 + 3 * (1 - emphasis),
          Paint()..color = AppColors.selectedHoldOutline,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HoldOverlayPainter oldDelegate) =>
      oldDelegate.board != board ||
      oldDelegate.interactive != interactive ||
      oldDelegate.emphasis != emphasis ||
      !setEquals(oldDelegate.selectedHoldIds, selectedHoldIds) ||
      oldDelegate.photoRect != photoRect;
}
