import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart' show Chat, Msg;
import 'package:ripplo/core/direct_document.dart' show documentChannel;
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'simplex_test.dart' show Mailbox, phone;

class _SeriesMailbox extends Mailbox {
  @override
  String get filesFolder => '/test-xftp';
}

Map<String, Object?> _item(XftpPart part, {bool incoming = false}) => {
  'deliveryRoute': 'xftp', 'xfKey': 'local', 'xfPart': part.metadata,
  'chatId': 'peer', 'from': incoming ? 'peer' : 'me',
  'id': incoming ? 'peer.${part.id}' : part.id,
  'att': {'kind': 'file', 'name': part.label, 'size': part.size},
  if (!incoming) 'xfPlan229': true,
  if (!incoming) 'status': 'xftpSent',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('229 one aggregate action loads off-page rows in order and exports once', () async {
    final user = await phone('Ana', _SeriesMailbox());
    user.state.chats.add(Chat(user.state.map({'id': 'peer', 'type': 'direct'})));
    final first = XftpPart.first('archive.dat', 2 * XftpPart.bytes + 1);
    Map<String, Object?> saved(XftpPart part) => {
      ..._item(part, incoming: true), 'ts': part.index + 1,
      'xfKey': base64Encode(List.filled(32, part.index)), 'xfSaved': true,
    };
    final last = Msg(user.state.map(saved(first.at(2))));
    final bridge = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final exports = <Map>[];
    bridge.setMockMethodCallHandler(documentChannel, (call) async {
      expect(call.method, 'xftpSave');
      exports.add(call.arguments as Map);
      return true;
    });
    addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
    XftpQueue work() => XftpQueue(3, () => true, () {});
    await user.core.db.putMsg(saved(first.at(2)));
    await user.core.db.putMsg(saved(first));
    expect(await user.core.xftp.downloadAndSave(last, work()), isNull);
    expect(exports, isEmpty);
    await user.core.db.putMsg(saved(first.at(1)));
    expect(await user.core.xftp.downloadAndSave(last, work()), isTrue);
    expect(exports, hasLength(1));
    expect(exports.single['name'], first.name);
    expect(exports.single['size'], first.total);
    final pieces = exports.single['parts'] as List;
    expect(pieces, hasLength(3));
    for (var i = 0; i < pieces.length; i++) {
      expect(pieces[i]['path'], '/test-xftp/${first.at(i).id}.mxf');
      expect(pieces[i]['size'], first.at(i).size);
      expect(pieces[i]['key'], List.filled(32, i));
    }
  });

  test('229 multipart checkpoint reopens encrypted and binds original content', () async {
    final raw = MemoryRawStore();
    final vault = Vault(List.filled(32, 7));
    final db = Db(raw, vault);
    final first = XftpPart.first('private-filename.zip', 2 * XftpPart.bytes + 1);
    final hashes = Uint8List.fromList(List.generate(96, (i) => i));
    final checkpoint = XftpCheckpoint.create('peer', first, hashes);
    final key = XftpCheckpoint.key(first);
    await db.put('kv', key, checkpoint.record(2));
    final bytes = (await raw.get('kv', key))!;
    expect(utf8.decode(bytes, allowMalformed: true), isNot(contains(first.name)));
    expect(utf8.decode(bytes, allowMalformed: true), isNot(contains(checkpoint.digest)));
    await db.close();
    final reopened = Db(raw, vault);
    addTearDown(reopened.close);
    final data = await reopened.get('kv', key);
    final restored = XftpCheckpoint.read(data, 'peer', first.at(1))!;
    expect(restored.first.id, first.id);
    expect(restored.matches(hashes), isTrue);
    hashes[95] ^= 1;
    expect(restored.matches(hashes), isFalse);
    expect(restored.matches(Uint8List(32)), isFalse);
    expect(XftpCheckpoint.read(data, 'other', first), isNull);
    expect(XftpCheckpoint.read(data, 'peer', XftpPart.first(first.name, first.total)), isNull);
    expect(restored.next([_item(first), _item(first.at(1)), null]), 2);
    expect(restored.first.at(2).size, 1);
    expect(() => restored.record(1), throwsA(isA<SxException>()));
  });

  test('229 no replay of unknown, failed, removed, detached or mismatched uploads', () {
    final first = XftpPart.first('a.bin', 3 * XftpPart.bytes);
    final data = XftpCheckpoint.create('peer', first, Uint8List(96)).record(2);
    final plan = XftpCheckpoint.read(data, 'peer', first)!;
    final a = _item(first), b = _item(first.at(1));
    expect(plan.next([a, {...b, 'status': 'delivered'}, null]), 2);
    for (final second in <Map?>[
      null, a, {...b, 'status': 'xftpUnknown'}, {...b, 'status': 'xftpFailed'},
      {...b, 'xfIntent': 'pending'}, {...b, 'xfDetached': true},
      {...b, 'unsent': true}, {...b, 'xfPlan229': false},
      {...b, 'chatId': 'other'}, {...b, 'status': 'xftpSending'},
    ]) {
      expect(() => plan.next([a, second, null]), throwsA(isA<SxException>()));
    }
    expect(() => plan.next([a, b, _item(first.at(2))]), throwsA(isA<SxException>()));
  });

  test('229 series progress weights bytes and ignores repeated or unrelated rows', () {
    final first = XftpPart.first('a.bin', 2 * XftpPart.bytes + 1);
    final progress = XftpSeriesStatus(first, true);
    progress.add(_item(first), 'peer');
    progress.add(_item(first), 'peer');
    progress.add(_item(first.at(1), incoming: true), 'peer');
    progress.add(_item(first.at(1)), 'other');
    progress.add(_item(XftpPart.first(first.name, first.total)), 'peer');
    expect(progress.known, 1);
    expect(progress.complete, 1);
    expect(progress.resumable, isTrue);
    expect(progress.percent, 49);
    progress.add({..._item(first.at(1)), 'status': 'xftpSending'}, 'peer', percent: 50);
    expect(progress.percent, 74);
    progress.add(_item(first.at(1)), 'peer');
    expect(progress.percent, 99);
    final copy = progress.copy();
    copy.add(_item(first.at(2)), 'peer');
    expect(copy.percent, 100);
    expect(copy.resumable, isFalse);
    expect(progress.percent, 99);
    expect(copy.allDelivered, isFalse);
  });

  test('229 invitation is eligible for explicit download but not premature export', () {
    final first = XftpPart.first('g.zip', 2 * XftpPart.bytes);
    final row = _item(first, incoming: true);
    expect(first.matchesRow(row, 'peer', false), isFalse);
    expect(first.matchesRow(row, 'peer', false, allowPending: true), isTrue);
    final summary = XftpSeriesStatus(first, false)..add(row, 'peer', percent: 100);
    expect(summary.complete, 0);
    expect(summary.resumable, isFalse);
    summary.add({...row, 'xfSaved': true}, 'peer');
    expect(summary.percent, 50);
    summary.add({...row, 'xfInvalid': true}, 'peer');
    expect(summary.broken, isTrue);
    expect(summary.percent, 0);
  });

  test('229 stopping a paused queue releases the source exactly once', () async {
    var released = 0;
    final queue = XftpQueue(2, () => true, () {})
      ..paused = true
      ..onStop = () => released++;
    final pending = expectLater(queue.startNext(), throwsA(isA<SxException>()));
    queue.stop();
    queue.stop();
    await pending;
    expect(released, 1);
    expect(queue.started, 0);
  });
}
