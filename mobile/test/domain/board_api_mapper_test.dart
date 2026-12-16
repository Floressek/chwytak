import 'package:chwytak/features/boards/data/board_api_mapper.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'maps the latest published geometry, type, version and signed photo URL',
    () {
      final local = initialBoards.first;
      final localHold = local.holds.first;
      final mapped = BoardApiMapper.fromApi({
        'id': local.id,
        'name': 'Beastmaker 1000 – opublikowana wersja',
        'version': 4,
        'image_url': 'https://media.example/signed-image-url',
        'holds': [
          {
            'id': localHold.id,
            'name': 'Zaktualizowany chwyt',
            'type': 'EDGE',
            'position': {'x': 0.1, 'y': 0.2, 'width': 0.3, 'height': 0.4},
          },
        ],
      }, localBoards: initialBoards);

      expect(mapped, isNotNull);
      expect(mapped!.serverVersion, 4);
      expect(mapped.photoUrl, 'https://media.example/signed-image-url');
      expect(mapped.holds, hasLength(1));
      expect(mapped.holds.single.label, 'Zaktualizowany chwyt');
      expect(mapped.holds.single.shape.name, 'edge');
      expect(mapped.holds.single.left, 0.1);
      expect(mapped.holds.single.top, 0.2);
      expect(mapped.photoAsset, local.photoAsset);
    },
  );

  test(
    'retains the local hold target if old API data has no position object',
    () {
      final local = initialBoards.first;
      final localHold = local.holds.first;
      final mapped = BoardApiMapper.fromApi({
        'id': local.id,
        'version': 2,
        'holds': [
          {'id': localHold.id, 'name': 'Legacy hold', 'type': 'JUG'},
        ],
      }, localBoards: initialBoards);

      expect(mapped, isNotNull);
      expect(mapped!.holds.single.left, localHold.left);
      expect(mapped.holds.single.top, localHold.top);
    },
  );
}
