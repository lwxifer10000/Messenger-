import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'internet_routes_test.dart' show StableMesh;

void main() {
  test(
    'upgrade removes only chat folders and is safe on the next launch',
    () async {
      final raw = MemoryRawStore();
      final mesh = StableMesh();
      Core make() => Core(mesh: mesh, raw: raw, notifier: (_) {});
      final before = make();
      await before.init();
      await before.createProfile('Ana');
      final chats = [
        {
          'id': 'direct',
          'type': 'direct',
          'name': 'Dan',
          'pinned': true,
          'lastText': 'Salut',
          'unread': 3,
          'lastTs': 234,
        },
        {
          'id': 'team',
          'type': 'group',
          'name': 'Familie',
          'archived': true,
          'members': ['Ana', 'Dan'],
          'lastTs': 123,
        },
      ];
      for (final item in chats) {
        await before.db.put('chats', item['id'] as String, {
          ...item,
          'folder': 'Veche',
        });
      }
      await before.close();
      for (var i = 0; i < 2; i++) {
        final current = make();
        try {
          await current.init();
          expect(current.state.chats, hasLength(2));
          for (final expected in chats) {
            final id = expected['id'] as String;
            expect(current.chatOf(id)!.containsKey('folder'), isFalse);
            expect(await current.db.get('chats', id), expected);
          }
        } finally {
          await current.close();
        }
      }
    },
  );
}
