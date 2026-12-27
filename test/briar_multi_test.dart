import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/briar_chunks.dart';
import 'package:ripplo/routing/private_routes.dart';

void main() {
  final room = 'f' * 64;
  late Map<String, Map> store;
  BriarWindow make(String slot) =>
      BriarWindow(slot, () => true, () async => store[slot] ?? {}, (m) async {
          store[slot] = jsonDecode(jsonEncode(m)) as Map;
        })
        ..authorScope = 'a' * 64
        ..author = slot * 64
        ..ready = true
        ..privateGroups = true
        ..automatic = true
        ..groupFiles = true;

  Future<void> joined(List<BriarWindow> peers) async {
    expect(await peers.first.createGroup('Team', peers.skip(1).toList()), true);
    expect(peers.map((w) => w.entries.first['salt']).toSet(), hasLength(1));
    expect(peers.map((w) => w.entries.first['stamp']).toSet(), hasLength(1));
    for (final w in peers) {
      w.entries[0] = {...w.entries.first, 'room': room, 'pending': false};
      w.entries.add({'room': room, 'kind': 'joinLocal', 'pending': false});
    }
  }

  test(
    'messaging-only peer cannot receive group invitations or files',
    () async {
      final a = make('a'), b = make('b')..privateGroups = false;
      expect(await a.createGroup('Team', [b]), isFalse);
      expect(await b.createGroup('Team'), isFalse);
      expect(a.entries, isEmpty);
      expect(b.entries, isEmpty);
      b.privateGroups = true;
      await joined([a, b]);
      b.privateGroups = false;
      expect(await b.groupFile(room, Uint8List(20)), isFalse);
    },
  );

  setUp(() {
    store = {};
  });
  test(
    'timed Briar invitation expires but cannot erase accepted membership',
    () async {
      for (final accepted in [false, true]) {
        final id = 'c' * 64;
        store['1'] = {
          'entries': [
            {
              'room': room,
              'kind': 'invite',
              'out': false,
              'expires': 1,
              'mid': id,
              'event': {
                'signature': 'proof',
                'note': 'private',
                'inviteTimer': 60000,
              },
            },
            if (accepted) {'room': room, 'kind': 'accept', 'out': true},
          ],
        };
        final w = make('1');
        await w.restore();
        expect(jsonEncode(store['1']), isNot(contains('private')));
        expect(w.hasRoomEvent(room, 'invite'), accepted);
        if (accepted) {
          expect(w.entries.first['event']['signature'], 'proof');
          expect(w.entries.first.containsKey('expires'), false);
        } else {
          expect(store['1']!['expired'], contains(id));
        }
        await w.close();
      }
    },
  );
  test(
    'storage failure in a later pairing cancels earlier queued invitations',
    () async {
      final a = make('1');
      final b =
          BriarWindow(
              'other',
              () => true,
              () async => {},
              (_) async => throw StateError('storage'),
            )
            ..authorScope = a.authorScope
            ..automatic = true
            ..author = 'b' * 64;
      await expectLater(a.createGroup('Project', [b]), throwsStateError);
      expect(a.entries, isEmpty);
      expect(store[a.slot]!['entries'], isEmpty);
      expect(await a.createGroup('Retry'), true);
    },
  );
  test(
    'multi invite requires matching explicit scope and distinct identities',
    () async {
      final a = make('1'), b = make('2')..authorScope = '';
      expect(await a.createGroup('Team', [b]), false);
      b.authorScope = a.authorScope;
      expect(await a.createGroup('Team', [b, b]), false);
      expect(store, isEmpty);
      await joined([a, b]);
      expect(a.primary(room), true);
      expect(b.primary(room), false);
      expect(await b.groupAction(room, 'post', 'fork'), false);
      for (final w in [a, b]) {
        w.pairedWindows = () => {a: 'first', b: 'second'};
      }
      a.entries.add({'room': room, 'kind': 'decline'});
      expect(b.primary(room), true);
      expect(await b.groupAction(room, 'post', 'continuăm'), true);
    },
  );
  test(
    'replay across contacts filters direct, pending consent, revoked and duplicate records',
    () async {
      final a = make('1'), b = make('2'), c = make('3'), x = make('4');
      await joined([a, b, c]);
      b.entries.add({'text': 'private', 'out': false});
      b.entries.add({
        'room': room,
        'kind': 'post',
        'out': false,
        'event': {
          'id': 'p',
          'kind': 'post',
          'room': room,
          'wire': 'signed',
          'text': 'public',
          'time': 30,
        },
      });
      c.entries.last['pending'] = true;
      await c.syncRooms([a, b]);
      expect(c.entries, hasLength(2));
      c.entries.last['pending'] = false;
      await c.syncRooms([a, b]);
      await c.syncRooms([a, b]);
      expect(c.entries, hasLength(3));
      expect(c.entries.last['event']['wire'], 'signed');
      expect(jsonEncode(c.entries), isNot(contains('private')));
      await x.syncRooms([b]);
      expect(x.entries, isEmpty);
      b.entries.add({'room': room, 'kind': 'closed'});
      await a.syncRooms([b, c]);
      expect(a.entries, hasLength(2));
    },
  );

  test(
    'missing parent does not block independent BSP records after restart',
    () async {
      final a = make('1'), b = make('2'), c = make('3');
      await joined([a, b, c]);
      Map record(String id, String kind, {String? parent, String? previous}) =>
          {
            'room': room,
            'kind': kind,
            'mid': id,
            'out': false,
            'event': {
              'room': room,
              'id': id,
              'kind': kind,
              'wire': 'signed',
              'parent': ?parent,
              'previous': ?previous,
            },
          };
      b.entries.addAll([
        record('join-b', 'join'),
        record('reply', 'post', parent: 'parent', previous: 'join-b'),
        record('later', 'post', previous: 'reply'),
        record('part', 'piece', previous: 'join-b')
          ..['event']['frame'] = 'AQ==',
      ]);
      await c.syncRooms([b]);
      expect(c.entries.skip(2).map((e) => e['mid']), ['join-b', 'part']);
      final restored = make('3');
      await restored.restore();
      a.entries.addAll([
        record('join-a', 'join'),
        record('parent', 'post', previous: 'join-a'),
      ]);
      await restored.syncRooms([a, b]);
      await restored.syncRooms([a, b]);
      expect(restored.entries.skip(2).map((e) => e['mid']), [
        'join-b',
        'part',
        'join-a',
        'parent',
        'reply',
        'later',
      ]);
      await restored.close();
    },
  );

  test(
    'forward group file only to negotiated members, including after reconnection',
    () async {
      final a = make('1'), b = make('2'), c = make('3');
      await joined([a, b, c]);
      final data = Uint8List.fromList(List.generate(50000, (i) => i % 199));
      expect(await a.groupFile(room, data), true);
      var n = 0;
      for (final r in a.entries.where((r) => r['kind'] == 'piece')) {
        r['event'] = {
          'kind': 'piece',
          'room': room,
          'id': 'part${n++}',
          'time': n,
          'wire': 'signed',
          'frame': r['frame'],
          'member': 'host',
          'name': 'host',
        };
      }
      c.groupFiles = false;
      await c.syncRooms([a, b]);
      expect(c.entries, hasLength(2));
      await b.syncRooms([a, c]);
      expect(BriarGroupFile.collect(b.entries, room).single.bytes(), data);
      final resume = make('2');
      await resume.restore();
      await resume.syncRooms([a, c]);
      expect(resume.entries, hasLength(4));
      expect(BriarGroupFile.collect(resume.entries, room).single.bytes(), data);
      await resume.close();
    },
  );
  for (final size in [1, 30720, 30721, 1048576]) {
    test(
      'signed group file $size bytes survives restart and reorder',
      () async {
        final a = make('1'), b = make('2');
        await joined([a, b]);
        final bytes = Uint8List.fromList(List.generate(size, (i) => i % 251));
        expect(
          await a.groupFile(room, bytes, name: '../Școală\u202e.pdf'),
          true,
        );
        final restored = make('1');
        await restored.restore();
        final data = BriarGroupFile.collect(
          restored.entries.reversed.toList(),
          room,
        ).single;
        expect(data.filename, 'Școală.pdf');
        expect(data.confirmed, 0);
        expect(data.bytes(), bytes);
        expect(BriarGroupFile.collect(restored.entries, 'another'), isEmpty);
        final raw = base64Decode(data.frames[0]!);
        raw.last ^= 1;
        data.frames[0] = base64Encode(raw);
        expect(data.bytes, throwsFormatException);
        await restored.close();
      },
    );
  }
  test(
    'no silent file transfer without negotiation or after group closes',
    () async {
      final a = make('1');
      await joined([a]);
      a.groupFiles = false;
      expect(await a.groupFile(room, Uint8List(20)), false);
      a.groupFiles = true;
      expect(await a.groupFile(room, Uint8List(BriarChunks.limit + 1)), false);
      a.entries.add({'room': room, 'kind': 'closed'});
      expect(await a.groupFile(room, Uint8List(10)), false);
    },
  );
}
