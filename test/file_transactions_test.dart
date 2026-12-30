import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/util/byte_encoding.dart' show utf8;

class _InterruptStore extends MemoryRawStore {
  int snapshots = 0;
  bool interrupt = false;
  @override
  Future<void> changed() async {
    snapshots++;
    if (interrupt) throw StateError('interrupted snapshot');
  }
}

void main() {
  final vault = Vault(List.filled(32, 7));
  final part = XftpPart.first('archive', 3 * XftpPart.bytes);
  final plan = XftpCheckpoint.create('peer', part, Uint8List(96));
  final key = XftpCheckpoint.key(part);
  Map<String, Object?> row(XftpPart piece) => {
    'id': piece.id, 'chatId': 'peer', 'from': 'me', 'ts': 8,
    'status': 'xftpSending', 'deliveryRoute': 'xftp',
    'xfKey': 'local', 'xfPlan229': true, 'xfPart': piece.metadata,
    'xfIntent': 'a' * 64, 'xfLane': 7,
    'att': {'kind': 'file', 'name': piece.label, 'size': piece.size},
  };
  late _InterruptStore raw;
  late Db db;
  bool current() => true;
  Future<XftpReservation?> stage(int index) => db.stageXftpIntent(
      row(part.at(index)), key, index == 0 ? null : plan.record(index),
      plan.record(index + 1), current: current);

  setUp(() {
    raw = _InterruptStore();
    db = Db(raw, vault);
  });
  tearDown(() => db.close());

  test('230 interrupted XFTP staging leaves no partial message, lookup or checkpoint', () async {
    raw.interrupt = true;
    await expectLater(stage(0), throwsStateError);
    raw.interrupt = false;
    expect(raw.length, 0);
    expect(await db.fileChecks(reset: false), isEmpty);
    expect(await stage(1), isNull);
    final entry = (await stage(0))!;
    expect(raw.snapshots, 2);
    expect(await db.get('kv', key), plan.record(1));
    expect(await db.fileChecks(reset: false), [row(part)]);
    expect(await stage(0), isNull);
    expect(await db.cancelXftpIntent(entry), isTrue);
    expect(await db.get('kv', key), isNull);
    expect(await db.hasMsg(part.id), isFalse);
    expect(await db.fileChecks(reset: false), isEmpty);
  });

  test('230 restart retains unknown upload and rejects stale cancellation or replay', () async {
    final entry = (await stage(0))!;
    await db.close();
    db = Db(raw, vault);
    final checks = await db.fileChecks(reset: false);
    final saved = XftpCheckpoint.read(await db.get('kv', key), 'peer', part)!;
    expect(() => saved.next([checks.single, null, null]), throwsA(isA<SxException>()));
    expect(await stage(0), isNull);
    expect(await db.cancelXftpIntent(entry), isFalse);
    final done = row(part)..remove('xfIntent');
    done['status'] = 'xftpSent';
    await db.putMsg(done);
    final second = (await stage(1))!;
    raw.interrupt = true;
    await expectLater(db.cancelXftpIntent(second), throwsStateError);
    raw.interrupt = false;
    expect(await db.get('kv', key), plan.record(2));
    expect(await db.fileChecks(reset: false), [row(part.at(1))]);
    expect(await db.cancelXftpIntent(second), isTrue);
    expect(await db.get('kv', key), plan.record(1));
    expect(await db.hasMsg(part.id), isTrue);
    expect(await db.hasMsg(part.at(1).id), isFalse);
    final fresh = (await stage(1))!;
    await db.putMsg({...row(part.at(1)), 'xfItem': 17});
    expect(await db.cancelXftpIntent(fresh), isFalse);
    expect((await db.fileChecks(reset: false)).single['xfItem'], 17);
    expect(await db.get('kv', key), plan.record(2));
  });

  const file = (id: 'p.msg', peer: 'p', blob: 'b', size: 2);
  final bytes = Uint8List.fromList([7, 9]);
  final missing = <String, Object?>{
    'id': file.id, 'chatId': file.peer, 'from': 'p', 'status': 'received',
    'attachmentMissing': true, 'ts': 9,
    'att': {'kind': 'file', 'attId': 'b', 'size': 2},
  };

  Future<AttachmentRecovery> prepare() async {
    await db.putMsg(missing);
    final request = await db.recoveryRequest(file, current: current);
    final sealed = await vault.seal(bytes, utf8('blobs/b'));
    return (await db.reviewRecovery(file, request!, sealed, current: current))!;
  }

  test('230 interrupted recovery cannot leave a blob behind a missing flag', () async {
    final review = await prepare();
    addTearDown(review.discard);
    raw.interrupt = true;
    await expectLater(db.restoreMissing(review, current: current), throwsStateError);
    raw.interrupt = false;
    expect(await db.get('messages', file.id), missing);
    expect(await db.has('blobs', file.blob), isFalse);
    final snapshots = raw.snapshots;
    expect(await db.restoreMissing(review, current: current), isTrue);
    expect(raw.snapshots - snapshots, 1);
    expect(await db.getBin('blobs', file.blob), bytes);
    expect(await db.get('messages', file.id), {...missing}..remove('attachmentMissing'));
  });

  test('230 an edit by another database client wins over an older reviewed archive', () async {
    final review = await prepare();
    addTearDown(review.discard);
    final edit = {...missing, 'text': 'new caption'};
    await Db(raw, vault).putMsg(edit);
    expect(await db.restoreMissing(review, current: current), isFalse);
    expect(await db.get('messages', file.id), edit);
    expect(await db.has('blobs', file.blob), isFalse);
  });
}
