import 'package:material_ui/material_ui.dart';

/// Keeps the main action above the gesture area while content scrolls.
class ActionBar extends StatelessWidget {
  const ActionBar({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(18, 10, 18, 14),
    child: SizedBox(width: double.infinity, child: child),
  );
}

class Metric extends StatelessWidget {
  const Metric(this.value, this.label, {super.key});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: text.headlineMedium?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(label, style: text.bodySmall),
      ],
    );
  }
}

class Caption extends StatelessWidget {
  const Caption(this.label, {super.key, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    label.toUpperCase(),
    style: TextStyle(
      fontSize: 12,
      letterSpacing: 1.3,
      fontWeight: FontWeight.w800,
      color: color ?? Theme.of(context).colorScheme.primary,
    ),
  );
}

/// Gives new content a brief entrance without keeping the old controls tappable.
class Reveal extends StatelessWidget {
  const Reveal({required this.child, this.delay = Duration.zero, super.key});
  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    const duration = Duration(milliseconds: 260);
    final total = duration + delay;
    return TweenAnimationBuilder<double>(
      duration: total,
      tween: Tween(begin: 0, end: 1),
      curve: Interval(
        delay.inMilliseconds / total.inMilliseconds,
        1,
        curve: Curves.easeOutCubic,
      ),
      child: child,
      builder: (context, value, child) => Transform.translate(
        offset: Offset(0, 12 * (1 - value)),
        child: Opacity(opacity: value, child: child),
      ),
    );
  }
}
