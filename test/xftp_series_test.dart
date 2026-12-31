import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart' show Chat, Msg;
import 'package:ripplo/core/direct_document.dart' show documentChannel;
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'core_msgs_test.dart' show nodes, waitFor;
import 'simplex_test.dart' show Mailbox, pair, phone;

class _SeriesMailbox extends Mailbox {
  @override
  String get filesFolder => '/test-xftp';
  @override
  bool get filesReady => true;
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

  test('231 unlocked paired core rechecks a restored grant before sealing only the next piece', () async {
    nodes.clear();
    final x = _SeriesMailbox(), y = _SeriesMailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    final core = a.core;
    final first = XftpPart.first('archive.dat', 2 * XftpPart.bytes + 1);
    final changed = XftpPart.first(first.name, first.total);
    final hashes = Uint8List(96);
    final bridge = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final reopened = <String>[], sealed = <int>[], forgotten = <String>[];
    final released = <String>[];
    bridge.setMockMethodCallHandler(documentChannel, (call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'xftpReopen':
          reopened.add(args['id'] as String);
          return 'picker-${args['id']}';
        case 'xftpCapacity':
          return true;
        case 'xftpPlan':
          return args['token'] == 'picker-${first.id}' ? hashes : (Uint8List(96)..[0] = 1);
        case 'xftpSeal':
          // Model a provider closing the stream. Never submit to an external SDK.
          sealed.add(args['offset'] as int);
          return null;
        case 'xftpForget':
          forgotten.add(args['id'] as String);
          return true;
        case 'discardPick':
          released.add(args['token'] as String);
          return null;
        default:
          throw UnsupportedError(call.method);
      }
    });
    addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
    var unlocked = false;
    core.xftp.foregroundUnlocked = () => unlocked;
    final time = DateTime.now().millisecondsSinceEpoch;
    for (final part in [first, changed]) {
      await core.db.putMsg({..._item(part), 'chatId': b.id, 'ts': time});
      await core.db.put('kv', XftpCheckpoint.key(part),
          XftpCheckpoint.create(b.id, part, hashes).record(1));
      await core.db.put('kv', '${XftpSource.root}/${part.id}', {
        'self': a.id, 'peer': b.id, 'identity': core.contactOf(b.id)!.ik, 'created': time,
      });
    }
    await core.mobile.sync();
    expect(reopened, isEmpty);
    unlocked = true;
    await core.mobile.sync();
    await waitFor(() => released.length == 2 && forgotten.contains(changed.id));
    expect(reopened, unorderedEquals([first.id, changed.id]));
    expect(sealed, [XftpPart.bytes]);
    expect(await core.db.get('messages', first.at(1).id), isNull);
    expect(await core.db.get('kv', '${XftpSource.root}/${changed.id}'), isNull);
    expect(await core.db.get('kv', XftpCheckpoint.key(first)), isNotNull);
  });

  for (final cause in ['call', 'background', 'lock', 'pause', 'stop', 'revoked', 'changed']) {
    test('232 saved XFTP series handles $cause without replaying the first part', () async {
      nodes.clear();
      final x = _SeriesMailbox(), y = _SeriesMailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      final core = a.core;
      final transfer = core.xftp;
      final first = XftpPart.first('large.dat', 2 * XftpPart.bytes + 1);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final row = {..._item(first), 'chatId': b.id, 'ts': stamp};
      final anchor = Msg(a.state.map(row));
      final hashes = Uint8List(first.count * 32);
      final key = '${XftpSource.root}/${first.id}';
      final progress = XftpCheckpoint.create(b.id, first, hashes).record(1);
      await core.db.putMsg(row);
      await core.db.put('kv', XftpCheckpoint.key(first), progress);
      await core.db.put('kv', key, {
        'self': a.id, 'peer': b.id, 'identity': core.contactOf(b.id)!.ik, 'created': stamp,
      });
      var unlocked = true;
      final alreadyPaused = {'pause', 'stop', 'revoked'}.contains(cause);
      final preflight = Completer<Uint8List>();
      final requests = <bool>[], pauseWrites = <bool>[], offsets = <int>[];
      var plans = 0, revoked = 0;
      final bridge = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      bridge.setMockMethodCallHandler(documentChannel, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'xftpReopen':
            final explicit = args['explicit'] == true;
            requests.add(explicit);
            if (alreadyPaused && !explicit) return {'paused': true};
            if (cause == 'revoked') return null;
            return 'test-pick-${requests.length}';
          case 'xftpPause':
            pauseWrites.add(args['pause'] as bool);
            return true;
          case 'xftpCapacity':
            return true;
          case 'xftpPlan':
            plans++;
            if (!alreadyPaused && plans == 1) return preflight.future;
            return cause == 'changed' ? (Uint8List(hashes.length)..[4] = 9) : hashes;
          case 'xftpSeal':
            offsets.add(args['offset'] as int);
            return null; // No SDK submission in this test.
          case 'xftpForget':
            revoked++;
            return true;
          case 'discardPick':
            return null;
          default:
            throw UnsupportedError(call.method);
        }
      });
      addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
      transfer.foregroundUnlocked = () => unlocked;
      await core.mobile.sync();
      if (alreadyPaused) {
        await waitFor(() => transfer.pausedSource(b.id, first));
        await core.mobile.sync();
        expect(await core.db.get('kv', key), isNotNull);
        expect(requests, [false]);
        expect(revoked, 0);
        expect(plans, 0);
        if (cause == 'stop') {
          await transfer.stopPaused(anchor);
          expect(transfer.resumePaused(anchor), isFalse);
        } else {
          expect(transfer.resumePaused(anchor), isTrue);
        }
      } else {
        await waitFor(() => plans == 1);
        if (cause == 'background') {
          a.mesh.emit('relayVisibility', {'background': true});
        } else if (cause == 'call') {
          a.state.call = {'peer': b.id, 'id': 'test', 'dir': 'in', 'status': 'ringing'};
        } else {
          unlocked = false;
          transfer.checkVisibility();
        }
        await waitFor(() => transfer.sending(first)?.stopped == true);
        preflight.complete(hashes);
        await waitFor(() => transfer.sending(first) == null);
        await core.mobile.sync();
        expect(requests, [false]);
        expect(offsets, isEmpty);
        expect(revoked, 0);
        if (cause == 'background') {
          a.mesh.emit('relayVisibility', {'background': false});
        } else if (cause == 'call') {
          a.state.call = null;
        } else {
          unlocked = true;
          transfer.checkVisibility();
        }
        await core.mobile.sync();
      }
      final blocked = {'stop', 'changed', 'revoked'}.contains(cause);
      await waitFor(() => blocked ? revoked == 1 : offsets.isNotEmpty);
      await waitFor(() => transfer.sending(first) == null);
      expect(requests, [false, if (cause != 'stop') alreadyPaused]);
      expect(offsets, [if (!blocked) XftpPart.bytes]);
      expect(pauseWrites, [if (cause == 'pause') false]);
      expect(plans, alreadyPaused ? (cause == 'pause' ? 1 : 0) : 2);
      expect(transfer.pausedSource(b.id, first), isFalse);
      expect(await core.db.get('kv', XftpCheckpoint.key(first)), progress);
      expect(await core.db.get('messages', first.at(1).id), isNull);
      expect(await core.db.get('kv', key), blocked ? isNull : isNotNull);
    });
  }

  test('231 slicer preserves the legacy wire shape and rejects mixed units', () {
    final old = XftpPart.first('a.bin', XftpPart.maxSize);
    expect(old.count, 16);
    expect(old.metadata.containsKey('unit'), isFalse);
    final first = XftpPart.first('a.bin', XftpPart.maxSize, sliced: true);
    expect(first.count, 128);
    final hashes = Uint8List(first.count * 32);
    final cp = XftpCheckpoint.create('peer', first, hashes).record(71);
    expect(XftpCheckpoint.read(cp, 'peer', first)?.matches(hashes), isTrue);
    expect(XftpCheckpoint.read({...cp}..remove('unit'), 'peer', first), isNull);
    final labels = <String>{};
    for (var i = 0; i < first.count; i++) {
      final piece = first.at(i);
      expect(piece.offset, i * XftpPart.slice);
      expect(piece.size, XftpPart.slice);
      expect(labels.add(piece.label), isTrue);
      expect(XftpPart.fromRow(_item(piece))?.unit, XftpPart.slice);
      for (final unit in [0, -1, 1234, XftpPart.bytes, null]) {
        final wrong = {..._item(piece), 'xfPart': {...piece.metadata, 'unit': unit}};
        expect(XftpPart.fromRow(wrong), isNull);
        expect(piece.matchesRow(wrong, 'peer', true), isFalse);
      }
    }
  });

  test('231 whole file ETA includes unseen pieces and drops stalled rates', () {
    final first = XftpPart.first('a.bin', 2 * XftpPart.bytes + 1, sliced: true);
    final summary = XftpSeriesStatus(first, true)..add(_item(first), 'peer');
    final active = {..._item(first.at(1)), 'status': 'xftpSending'};
    summary.add(active, 'peer', percent: 50, speed: XftpPart.slice ~/ 2);
    expect(summary.remainingSeconds, 30);
    expect(summary.copy().remainingSeconds, 30);
    summary.add(active, 'peer', percent: 70);
    expect(summary.remainingSeconds, isNull);
    summary.add({...active, 'status': 'xftpUnknown'}, 'peer', speed: 101);
    expect(summary.remainingSeconds, isNull);
    summary.add(_item(first.at(1)), 'peer', speed: 101);
    expect(summary.remainingSeconds, isNull);
  });

  test('231 auto restart is bound to account, peer, contact identity and time', () {
    final row = {'self': 'a', 'peer': 'b', 'identity': 'key', 'created': 120};
    expect(XftpSource.matches(row, 'a', 'b', 'key', 120), isTrue);
    expect(XftpSource.matches(row, 'a', 'b', 'key', 119), isFalse);
    expect(XftpSource.matches(row, 'a', 'b', 'key', 120 + XftpSource.lifetime), isFalse);
    expect(XftpSource.matches(row, 'c', 'b', 'key', 130), isFalse);
    expect(XftpSource.matches(row, 'a', 'c', 'key', 130), isFalse);
    expect(XftpSource.matches(row, 'a', 'b', 'changed', 130), isFalse);
    expect(XftpSource.matches(row, 'a', 'b', null, 130), isFalse);
    expect(XftpSource.matches(null, 'a', 'b', 'key', 130), isFalse);
  });

  test('231 pause can gate the current item before submission without advancing', () async {
    final events = <bool>[];
    final q = XftpQueue(2, () => true, () {})..onPause = events.add;
    await q.startNext();
    q.paused = true;
    q.paused = true;
    var submitted = false;
    final result = q.barrier().then((_) { submitted = true; });
    await Future<void>.delayed(Duration.zero);
    expect(submitted, isFalse);
    q.paused = false;
    await result;
    expect(q.started, 1);
    expect(events, [true, false]);
    q.paused = true;
    final stopped = expectLater(q.barrier(), throwsA(isA<SxException>()));
    q.cancel();
    await stopped;
    expect(q.cancelled, isTrue);
    expect(events, [true, false, true]);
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
