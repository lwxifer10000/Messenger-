import 'dart:convert';
import 'dart:typed_data';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/atlas_tiles.dart';

List<AtlasTile> zone(int x) => [
  for (final index in areaTiles((x: x, y: 30)))
    (index: index, features: <AtlasFeature>[]),
];
void main() {
  test('original cache opens, new zones reject swapped bundles', () async {
    final vault = Vault(Uint8List(32));
    final db = Db(MemoryRawStore(), vault);
    final plain = Uint8List.fromList([3, 5, 7]);
    final old = await vault.seal(plain, utf8.encode('messenger:atlas:v1'));
    expect(await db.openAtlas(old), plain);
    final sealed = await db.sealAtlas(plain, slot: 1);
    expect(await db.openAtlas(sealed, slot: 1), plain);
    await expectLater(db.openAtlas(sealed, slot: 2), throwsA(isA<Exception>()));
    await expectLater(db.openAtlas(old, slot: 1), throwsA(isA<Exception>()));
    await db.close();
  });

  test('legacy area, overlapping zones, refresh and selected deletion', () {
    final a = AtlasAreas();
    expect(a.filename(0), 'atlas-v1.bin');
    a.put(0, zone(12));
    a.put(1, zone(13));
    expect(a.tiles.length, 12);
    expect(a.destination((x: 12, y: 30)), 0);
    a.put(2, zone(50));
    expect(a.destination((x: 99, y: 30)), isNull);
    expect(a.destination((x: 13, y: 30)), 1);
    a.select(1);
    a.removeSelected();
    expect(a.tiles.length, 18);
    expect(a.center(0), (x: 12, y: 30));
    expect(a.destination((x: 99, y: 30)), 1);
    expect(a.center(2), (x: 50, y: 30));
  });
  test('damaged slot remains removable, adjacent zones remain accessible', () {
    final a = AtlasAreas()
      ..put(0, const [])
      ..put(1, zone(5));
    expect(a.destination((x: 51, y: 30)), 2);
    a.select(0);
    expect(a.tiles.length, 9);
    a.removeSelected();
    expect(a.selected, 1);
    expect(a.destination((x: 51, y: 30)), 0);
  });
}
