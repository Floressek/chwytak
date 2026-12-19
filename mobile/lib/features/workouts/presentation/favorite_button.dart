import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../application/workouts_providers.dart';

class FavoriteButton extends ConsumerWidget {
  const FavoriteButton({required this.workoutId, super.key});
  final String workoutId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoritePlansProvider);
    final selected = favorites.value?.contains(workoutId) ?? false;
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: selected ? 'Usuń z ulubionych' : 'Dodaj do ulubionych',
      onPressed: favorites.isLoading
          ? null
          : () async {
              try {
                if (favorites.hasError) ref.invalidate(favoritePlansProvider);
                await ref
                    .read(favoritePlansProvider.notifier)
                    .toggle(workoutId);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Nie udało się zapisać ulubionych. Spróbuj ponownie.',
                      ),
                    ),
                  );
                }
              }
            },
      icon: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutBack,
        transitionBuilder: (child, animation) =>
            ScaleTransition(scale: animation, child: child),
        child: Icon(
          selected ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          key: ValueKey(selected),
          color: selected ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
