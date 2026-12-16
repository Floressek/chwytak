import 'package:material_ui/material_ui.dart';

class DemoNotice extends StatelessWidget {
  const DemoNotice({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(compact ? 10 : 13),
      decoration: BoxDecoration(
        color: color.secondaryContainer.withValues(alpha: .58),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.offline_bolt_rounded,
            color: color.onSecondaryContainer,
            size: 19,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              'Tryb lokalny – treningi i ustawienia zapisują się na tym urządzeniu. Backend nie udostępnia jeszcze API treningowego.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: color.onSecondaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}
