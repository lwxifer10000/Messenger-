import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/services/atlas_tiles.dart';
import 'package:ripplo/ui/components/offline_atlas.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  test('bounded areas wrap at the dateline and stop at the poles', () {
    final cells = areaTiles((x: 0, y: 0));
    expect(cells.length, 6);
    expect(cells, contains((x: tileCount - 1, y: 0)));
    expect(areaTiles((x: 1, y: 1)).toSet().length, 9);
    expect(
      const AtlasCamera(
        Offset(.5, .5),
        16,
      ).move(Offset.zero, Offset.zero, 12).zoom,
      20,
    );
  });
  test(
    'bad geometry and truncated bundles cannot replace saved areas',
    () async {
      expect(
        () => parseAtlasTile((x: 0, y: 0), Uint8List.fromList([26, 55, 1])),
        throwsFormatException,
      );
      await expectLater(decodeArea(Uint8List(7)), throwsFormatException);
      await expectLater(decodeArea(Uint8List(8)), throwsFormatException);
      await expectLater(
        AtlasDownload(() => false).fetch((x: 0, y: 0)),
        throwsFormatException,
      );
    },
  );
  const sample = String.fromEnvironment('ATLAS_SAMPLE');
  if (sample.isNotEmpty) {
    testWidgets('render real offline urban vector tiles', (tester) async {
      final tiles = (await tester.runAsync(
        () => decodeArea(File(sample).readAsBytesSync()),
      ))!;
      expect(tiles.length, 9);
      expect(
        tiles.expand((t) => t.features).map((f) => f.layer).toSet(),
        containsAll([
          'building',
          'transportation',
          'transportation_name',
          'poi',
          'housenumber',
        ]),
      );
      final center = tiles[4].index;
      for (final theme in [Brightness.dark, Brightness.light]) {
        await pumpScreen(
          tester,
          Builder(
            builder: (context) => CustomPaint(
              painter: AtlasPainter(
                OfflineAtlas(),
                AtlasCamera(
                  Offset(
                    (center.x + .5) / tileCount,
                    (center.y + .5) / tileCount,
                  ),
                  16.7,
                ),
                const [],
                null,
                null,
                null,
                context.rc,
                detail: tiles,
              ),
            ),
          ),
          theme: theme,
        );
        expect(tester.takeException(), isNull);
      }
    });
  }
}
