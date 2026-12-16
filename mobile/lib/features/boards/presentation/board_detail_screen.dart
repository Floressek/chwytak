import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../widgets/board_map.dart';

class BoardDetailScreen extends ConsumerStatefulWidget {
  const BoardDetailScreen({required this.boardId, super.key});
  final String boardId;
  @override
  ConsumerState<BoardDetailScreen> createState() => _BoardDetailScreenState();
}

class _BoardDetailScreenState extends ConsumerState<BoardDetailScreen> {
  final Set<String> _selected = {};

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appControllerProvider);
    final board = state.boardById(widget.boardId);
    if (board == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Nie znaleziono chwytotablicy.')),
      );
    }
    final isSelected = state.selectedBoardId == board.id;

    return Scaffold(
      appBar: AppBar(title: const Text('Mapa chwytotablicy')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Text(board.name, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(
            board.manufacturer,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            board.description,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Interaktywna mapa',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        '${_selected.length} wybranych',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  BoardMap(
                    board: board,
                    selectedHoldIds: _selected,
                    onHoldTap: (hold) => setState(() {
                      if (!_selected.add(hold.id)) {
                        _selected.remove(hold.id);
                      }
                    }),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Dotknij zaznaczonego obszaru zdjęcia, aby go podświetlić. Obszary są wstępnie dopasowanymi polami dotykowymi, a nie oficjalnym schematem producenta — przed treningiem sprawdź, czy wskazują właściwy chwyt.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Dostępne chwyty',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          ...board.holds.map(
            (hold) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _selected.contains(hold.id)
                    ? Icons.check_circle
                    : Icons.circle_outlined,
                color: _selected.contains(hold.id)
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.outline,
              ),
              title: Text(hold.label),
              subtitle: Text(hold.shape.name),
              onTap: () => setState(() {
                if (!_selected.add(hold.id)) {
                  _selected.remove(hold.id);
                }
              }),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () async {
              await ref
                  .read(appControllerProvider.notifier)
                  .selectBoard(board.id);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Wybrano ${board.name}.')),
                );
              }
            },
            icon: Icon(
              isSelected ? Icons.check_rounded : Icons.grid_view_rounded,
            ),
            label: Text(
              isSelected ? 'AKTUALNIE WYBRANA' : 'USTAW JAKO MOJĄ TABLICĘ',
            ),
          ),
        ],
      ),
    );
  }
}
