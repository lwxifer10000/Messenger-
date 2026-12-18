import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';

import 'core_msgs_test.dart' show FakeMesh, nodes;

class _Device extends FakeMesh {
  final key = Uint8List(32);

  @override
  Future<({Uint8List key, bool insecure})> getDbKey() async =>
      (key: key, insecure: false);
}

void main() {
  test(
    'reopening a profile drops previous history, receipts and preview options',
    () async {
      nodes.clear();
      final core = Core(
        mesh: _Device(),
        raw: MemoryRawStore(),
        notifier: (_) {},
      );
      await core.init();
      await core.createProfile('Ana');
      await core.saveSettings({'readReceipts': true, 'autoVideoPreview': true});
      await core.db.putMsg({
        'chatId': 'peer',
        'id': 'old',
        'ts': 1,
        'text': 'old',
        'from': 'peer',
      });
      expect((await core.loadMessages('peer')).single.text, 'old');
      await core.db.delMsg('old');
      await core.db.putMsg({
        'chatId': 'peer',
        'id': 'new',
        'ts': 2,
        'text': 'new',
        'from': 'peer',
      });
      await core.db.put('kv', 'settings', {'appLock': true});
      await core.close();
      await core.init();
      expect(core.state.settings.appLock, isTrue);
      expect(core.state.settings.readReceipts, isFalse);
      expect(core.state.settings.autoVideoPreview, isFalse);
      expect((await core.loadMessages('peer')).single.text, 'new');
      await core.close();
    },
  );

  test(
    'opening a previous profile purges only carrier copies and their metadata',
    () async {
      nodes.clear();
      final device = _Device();
      final store = MemoryRawStore();
      Core open() => Core(mesh: device, raw: store, notifier: (_) {});
      final original = open();
      await original.init();
      await original.createProfile('Ana');
      expect(original.state.settings.autoVideoPreview, isFalse);
      await original.saveSettings({'autoVideoPreview': true});
      for (final id in ['number', 'both', 'option', 'plain']) {
        await original.db.put('contacts', id, {
          'id': id,
          'name': 'Mara',
          'verification': 'qr',
          if (id == 'number' || id == 'both') 'simNumber': '+40700000000',
          if (id == 'option' || id == 'both') 'smsFallback': 2,
        });
      }
      await original.db.putMsg({
        'chatId': 'both',
        'id': 'copy',
        'from': 'me',
        'ts': 123,
        'text': 'Original',
        'status': 'smsSubmitted',
        'deliveryRoute': 'sms',
        'undelivered': ['both'],
      });
      await original.db.del('kv', 'privacy77');
      await original.db.put('kv', 'outbox/copy', true);
      await original.db.put('chats', 'both', {
        'id': 'both',
        'lastText': 'Original',
        'lastTs': 123,
      });
      await original.db.putMsg({
        'chatId': 'both',
        'id': 'safe',
        'from': 'both',
        'ts': 101,
        'text': 'SMS +40700000000',
        're': {'mid': 'copy', 'text': 'Original'},
      });
      await original.db.putMsg({
        'chatId': 'orphan',
        'id': 'old',
        'from': 'me',
        'ts': 124,
        'status': 'smsUnknown',
      });
      await original.db.putMsg({
        'chatId': 'both',
        'id': 'old2',
        'from': 'me',
        'ts': 125,
        'deliveryRoute': 'mms',
      });
      await original.close();
      for (var start = 0; start < 2; start++) {
        final current = open();
        await current.init();
        expect(current.state.settings.autoVideoPreview, isTrue);
        for (final id in ['number', 'both', 'option', 'plain']) {
          final saved = await current.db.get('contacts', id) as Map;
          final contact = current.state.contact(id)!;
          for (final row in [saved, contact]) {
            expect(row.containsKey('simNumber'), isFalse);
            expect(row.containsKey('smsFallback'), isFalse);
            expect(row['name'], 'Mara');
            expect(row['verification'], 'qr');
          }
        }
        final copy = (await current.loadMessages('both')).single;
        expect(copy.id, 'safe');
        expect(copy.text, 'SMS +40700000000');
        expect(copy.re, isNull);
        expect(
          (await current.db.get('chats', 'both') as Map)['lastText'],
          copy.text,
        );
        for (final id in ['copy', 'old', 'old2']) {
          expect(await current.db.hasMsg(id), isFalse);
        }
        expect(await current.db.get('kv', 'privacy77'), true);
        expect(current.state.outbox, isEmpty);
        expect(await current.db.pendingMessages(), isEmpty);
        await current.close();
      }
    },
  );

  test(
    'an interrupted legacy dispatch cannot re-enter the encrypted queue',
    () {
      expect(
        Db.isPendingMessage({
          'from': 'me',
          'status': 'failed',
          'undelivered': ['peer'],
          'deliveryRoute': 'sms',
        }),
        isFalse,
      );
    },
  );
}
