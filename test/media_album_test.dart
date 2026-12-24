import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/media_album.dart';
import 'package:ripplo/ui/components/media_album_grid.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  setUpAll(setUpGoldens);
  setUp(nodes.clear);
  for (final group in [false, true]) {
    test(
      'mixed album survives encrypted chunk delivery group=$group',
      () async {
        final a = await user('Mara'), b = await user('Dan');
        await a.core.addContactFromLink(b.link);
        await unlock(a, b);
        var destination = b.id, source = a.id;
        if (group) {
          final c = await user('Ioana');
          await a.core.addContactFromLink(c.link);
          destination = source = (await a.core.createGroup('Friends', [
            b.id,
            c.id,
          ])).id;
          await waitFor(() => b.state.chats.any((e) => e.id == source));
        }
        final sample = await File(
          'test/support/album_sample.mp4',
        ).readAsBytes();
        final batch = newAlbum();
        for (var i = 0; i < 2; i++) {
          final m = await a.core.sendAttachment(
            destination,
            file(
              i == 0 ? fixturePng(5, 5) : sample,
              i == 0 ? 'image/png' : 'video/mp4',
            ),
            i == 0 ? 'image' : 'video',
            album: '$batch:$i',
            caption: i == 1 ? 'Weekend' : null,
          );
          await waitFor(() => m.status == 'delivered', 8000);
        }
        final rows = b.state.msgs(source)!.where((m) => m.att != null).toList();
        expect(rows, hasLength(2));
        expect(albumAt(rows.reversed.toList(), 0).map((m) => m.att!.kind), [
          'image',
          'video',
        ]);
        expect(rows.last.text, 'Weekend');
        expect(rows.last.att!.bytes, sample);
        expect(
          (await b.core.db.msgs(source)).where((e) => e['album'] != null),
          hasLength(2),
        );
      },
    );
  }
  final state = RipploState();
  final photo = fixturePng(12, 10);
  final album = newAlbum();
  Msg item(int i, {String from = 'peer', String? tag}) => Msg(
    state.map({
      'id': 'p$i',
      'chatId': 'chat',
      'from': from,
      'album': tag ?? '$album:$i',
      'att': {'kind': 'image', 'bytes': photo},
    }),
  );
  test(
    'outgoing album remains grouped while sending and never overstates receipts',
    () {
      final a = item(0, from: 'me')..status = 'sending';
      final b = item(1, from: 'me')
        ..status = 'delivered'
        ..['readByPeer'] = true;
      final batch = albumAt([a, b], 0);
      expect(batch, hasLength(2));
      expect(albumReceipt(batch).id, a.id);
      a.status = 'delivered';
      expect(albumReceipt(batch).id, a.id);
      a.status = 'failed';
      expect(albumAt([a, b], 0), isEmpty);
    },
  );
  test('never merge separate selections, authors or invalid tags', () {
    expect(albumAt([item(0), item(1, from: 'other')], 0), isEmpty);
    expect(albumAt([item(0), item(1, tag: '${newAlbum()}:1')], 0), isEmpty);
    expect(albumAt([item(0), item(1, tag: '$album:10')], 0), isEmpty);
  });
  testWidgets('seven photos in two rows, expand and open the last', (
    tester,
  ) async {
    final items = List.generate(7, (i) => item(i));
    var expanded = false;
    String? opened;
    await pumpScreen(
      tester,
      Center(
        child: SizedBox(
          width: 240,
          child: IntrinsicWidth(
            child: StatefulBuilder(
              builder: (context, change) => MediaAlbumGrid(
                items: items,
                open: (m) => opened = m.id,
                actions: (_) {},
                expanded: expanded,
                expand: () => change(() => expanded = true),
                tileKey: (m) => ValueKey(m.id),
              ),
            ),
          ),
        ),
      ),
      theme: Brightness.dark,
    );
    expect(find.byType(Image), findsNWidgets(5));
    await tester.tap(find.text('+2'));
    await tester.pump();
    expect(find.byType(Image), findsNWidgets(7));
    await tester.tap(find.byKey(const ValueKey('p6')));
    expect(opened, 'p6');
  });
}
