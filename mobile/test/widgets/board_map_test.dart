import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/boards/widgets/board_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('renders a bundled board photo and its hold overlay', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: BoardMap(board: initialBoards.first),
          ),
        ),
      ),
    );
    expect(find.byType(BoardMap), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BoardMap),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('tapping a hold reports the selected hold', (tester) async {
    String? selectedId;
    final board = initialBoards.first;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: BoardMap(
              board: board,
              onHoldTap: (hold) => selectedId = hold.id,
            ),
          ),
        ),
      ),
    );

    final boardRect = tester.getRect(find.byType(BoardMap));
    final firstHold = board.holds.first;
    await tester.tapAt(
      Offset(
        boardRect.left +
            (firstHold.left + firstHold.width / 2) * boardRect.width,
        boardRect.top +
            (firstHold.top + firstHold.height / 2) * boardRect.height,
      ),
    );
    await tester.pump();
    expect(selectedId, firstHold.id);
  });

  testWidgets(
    'the second board uses its own photo proportions for hit testing',
    (tester) async {
      String? selectedId;
      final board = initialBoards.last;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: BoardMap(
                board: board,
                onHoldTap: (hold) => selectedId = hold.id,
              ),
            ),
          ),
        ),
      );

      final rect = tester.getRect(find.byType(BoardMap));
      final hold = board.holds.first;
      await tester.tapAt(
        Offset(
          rect.left + (hold.left + hold.width / 2) * rect.width,
          rect.top + (hold.top + hold.height / 2) * rect.height,
        ),
      );
      await tester.pump();
      expect(selectedId, hold.id);
    },
  );
}
