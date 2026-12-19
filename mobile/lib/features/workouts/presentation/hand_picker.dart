import 'package:material_ui/material_ui.dart';

import '../domain/hold_assignment.dart';

/// Fingers seen from the climber's perspective, with thumbs facing inward.
class HandPicker extends StatelessWidget {
  const HandPicker({
    super.key,
    required this.leftHand,
    required this.selected,
    required this.onToggle,
  });

  final bool leftHand;
  final List<ClimbingFinger> selected;
  final ValueChanged<ClimbingFinger> onToggle;

  static const _names = {
    ClimbingFinger.thumb: 'Kciuk',
    ClimbingFinger.indexFinger: 'Wskazujący',
    ClimbingFinger.middle: 'Środkowy',
    ClimbingFinger.ring: 'Serdeczny',
    ClimbingFinger.little: 'Mały',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final thumbAngle = leftHand ? .58 : -.58;
    final hand = leftHand ? 'Lewa ręka' : 'Prawa ręka';
    final neutral = Color.alphaBlend(
      theme.colorScheme.onSurface.withValues(alpha: .18),
      theme.colorScheme.surfaceContainerHighest,
    );
    return Column(
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: AspectRatio(
              aspectRatio: 240 / 192,
              child: LayoutBuilder(
                builder: (context, box) {
                  final scale = box.maxWidth / 240;
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: CustomPaint(painter: _Palm(neutral, leftHand)),
                      ),
                      for (final (i, finger) in ClimbingFinger.values.indexed)
                        Positioned(
                          left: (leftHand ? 4 - i : i) * 48 * scale,
                          top: const [87, 16, 0, 10, 35][i] * scale,
                          width: 48 * scale,
                          bottom: (i == 0 ? 39 : 91) * scale,
                          child: Semantics(
                            label: '$hand, ${_names[finger]}',
                            selected: selected.contains(finger),
                            button: true,
                            child: Tooltip(
                              message: _names[finger]!,
                              excludeFromSemantics: true,
                              child: InkWell(
                                onTap: () => onToggle(finger),
                                borderRadius: BorderRadius.circular(22),
                                child: Transform.rotate(
                                  angle: i == 0 ? thumbAngle : 0,
                                  child: AnimatedContainer(
                                    duration:
                                        MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : const Duration(milliseconds: 150),
                                    margin: EdgeInsets.symmetric(
                                      horizontal: 5 * scale,
                                    ),
                                    padding: EdgeInsets.only(top: 10 * scale),
                                    alignment: Alignment.topCenter,
                                    decoration: BoxDecoration(
                                      color: selected.contains(finger)
                                          ? theme.colorScheme.primary
                                          : neutral,
                                      borderRadius: BorderRadius.vertical(
                                        top: Radius.circular(20 * scale),
                                        bottom: Radius.circular(9 * scale),
                                      ),
                                    ),
                                    child: Transform.rotate(
                                      angle: i == 0 ? -thumbAngle : 0,
                                      child: Icon(
                                        selected.contains(finger)
                                            ? Icons.check_rounded
                                            : Icons.add_rounded,
                                        size: 21 * scale,
                                        color: selected.contains(finger)
                                            ? theme.colorScheme.onPrimary
                                            : theme.colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          selected.isEmpty
              ? 'Dotknij palców na dłoni'
              : ClimbingFinger.values
                    .where(selected.contains)
                    .map((f) => _names[f]!)
                    .join(' · '),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _Palm extends CustomPainter {
  const _Palm(this.color, this.leftHand);
  final Color color;
  final bool leftHand;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 240, size.height / 192);
    if (leftHand) {
      canvas.translate(240, 0);
      canvas.scale(-1, 1);
    }
    final palm = Path()
      ..moveTo(53, 89)
      ..lineTo(235, 89)
      ..quadraticBezierTo(235, 146, 202, 166)
      ..lineTo(199, 186)
      ..lineTo(86, 186)
      ..quadraticBezierTo(83, 171, 71, 168)
      ..quadraticBezierTo(42, 159, 22, 139)
      ..lineTo(46, 119)
      ..quadraticBezierTo(54, 124, 53, 89)
      ..close();
    canvas.drawPath(palm, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Palm oldDelegate) =>
      oldDelegate.color != color || oldDelegate.leftHand != leftHand;
}
