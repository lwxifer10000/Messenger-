import 'dart:async';
import 'package:ripplo/routing/briar_chunks.dart';
import 'dart:convert';
import 'package:image/image.dart' as img;
import 'package:ripplo/util/briar_photo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'support/retired/native_routes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('messenger/nativeRoutes');
  final binary =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final slot = 'a' * 64, own = 'b' * 64, peer = 'c' * 64;
  final calls = <MethodCall>[];
  final frame = Uint8List.fromList([1, 4, 7]);
  test(
    'expired invitation keeps only pending refusal context until ACK',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      final invite = '1' * 64, refusal = '2' * 64;
      Map data = {
        'author': peer,
        'auto': true,
        'entries': [
          {
            'room': own,
            'kind': 'invite',
            'out': false,
            'expires': 1,
            'mid': invite,
            'event': {
              'id': invite,
              'time': 100,
              'name': 'secret',
              'note': 'private',
            },
          },
          {
            'room': own,
            'kind': 'decline',
            'out': true,
            'pending': true,
            'stamp': 101,
            'text': '',
          },
        ],
      };
      var sent = 0;
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            expect(call.arguments['history'].first, {
              'room': own,
              'kind': 'invite',
              'id': invite,
              'time': 100,
            });
            return 'handle';
          case 'briarPoll':
            return {
              'author': peer,
              'ready': true,
              'privateGroups': true,
              'mid': '',
              'acks': [if (sent == 2) refusal],
            };
          case 'briarGroup':
            expect(call.arguments['kind'], 'decline');
            sent++;
            return {'room': own, 'kind': 'decline', 'id': refusal, 'time': 101};
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      for (var attempt = 0; attempt < 2; attempt++) {
        final w = BriarWindow(slot, () => true, () async => data, (m) async {
          data = jsonDecode(jsonEncode(m)) as Map;
        });
        await w.restore();
        expect(jsonEncode(data), isNot(contains('private')));
        expect(jsonEncode(data), isNot(contains('secret')));
        expect(w.hasRoomEvent(own, 'invite'), false);
        await w.tick();
        if (attempt == 1) await w.tick();
        await w.close();
      }
      expect(sent, 2);
      expect(data['entries'], hasLength(1));
      expect(data['entries'].single['pending'], false);
    },
  );
  test(
    'sealed Messenger fallback requires negotiated BSP and isolates chat history',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      bool support = false, accepted = false;
      int delivered = 0, sent = 0, ready = 0;
      Map? incoming;
      Map? last;
      var pollCount = 0;
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            pollCount = 0;
            return 'handle';
          case 'briarPoll':
            last = call.arguments as Map;
            expect(last!['ackThrough'], pollCount == 0 ? null : pollCount);
            pollCount++;
            final packet = incoming;
            incoming = null;
            return {
              'ready': true,
              'author': peer,
              'envelopes': support,
              'mid': packet?['id'] ?? '',
              'text': '',
              'acks': [slot],
              'ackThrough': pollCount,
              'envelope': ?packet?['bytes'],
            };
          case 'briarEnvelope':
            sent++;
            expect(call.arguments['data'], frame);
            return slot;
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      final w = BriarWindow(
        slot,
        () => true,
        () async => {'author': peer, 'auto': true, 'entries': []},
        (m) async {},
      );
      w.onEnvelope = (bytes) async {
        expect(bytes, frame);
        delivered++;
        return accepted;
      };
      w.onRelayReady = () => ready++;
      await w.restore();
      await w.tick();
      expect(await w.relay(frame), false);
      support = true;
      await w.tick();
      expect(await w.relay(frame), true);
      expect(await w.relay(Uint8List(20)), false);
      incoming = {'id': own, 'bytes': frame};
      await w.tick();
      await w.tick();
      expect(last!['rejected'], true);
      accepted = true;
      incoming = {'id': peer, 'bytes': frame};
      await w.tick();
      await w.tick();
      expect(last!['saved'], peer);
      expect(last!['rejected'], isNull);
      expect(w.entries, isEmpty);
      expect(ready, 1);
      expect(delivered, 2);
      expect(sent, 1);
      w.retries['pending'] = (at: 12345, attempts: 2);
      w.networkChanged();
      await w.tick();
      expect(w.retries['pending']?.at, 12345);
      await w.tick();
      expect(w.canRelay, isTrue);
      expect(w.retries['pending']?.attempts, 2);
      w.network = () => false;
      expect(await w.relay(frame), false);
      await w.close();
      expect(w.retries, isEmpty);
    },
  );
  test(
    'creator resumes same signed invitation and waits for shared and join ACKs',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      Map data = {'author': peer, 'auto': true, 'entries': []};
      final sent = <String>[];
      final accept = '1' * 64,
          shared = '2' * 64,
          join = '3' * 64,
          post = '4' * 64,
          invite = '5' * 64;
      final ids = {
        'invite': invite,
        'closed': '6' * 64,
        'join': join,
        'shared': shared,
        'post': post,
      };
      Map event(String id, String kind) => {
        'id': id,
        'kind': kind,
        'room': own,
        'time': 1,
      };
      Map? incoming;
      final attempts = <Map>[];
      var acks = <String>[];
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            if (sent.isNotEmpty) {
              expect(call.arguments['history'], hasLength(1));
            }
            return 'handle';
          case 'briarPoll':
            final e = incoming;
            incoming = null;
            return {
              'ready': true,
              'privateGroups': true,
              'author': peer,
              'mid': e?['id'] ?? '',
              'text': '',
              'acks': acks,
              'event': ?e,
            };
          case 'briarGroup':
            final kind = call.arguments['kind'] as String;
            sent.add(kind);
            if (kind == 'invite') {
              attempts.add(call.arguments as Map);
              return {
                ...event(invite, kind),
                'name': 'Echipă',
                'creator': true,
              };
            }
            return {
              ...event(ids[kind]!, kind),
              'parent': ?call.arguments['parent'],
            };
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      Future<BriarWindow> boot() async {
        final w = BriarWindow(slot, () => true, () async => data, (m) async {
          data = jsonDecode(jsonEncode(m)) as Map;
        });
        await w.restore();
        return w;
      }

      var live = await boot();
      expect(await live.createGroup(' '), false);
      expect(await live.createGroup('Ș' * 51), false);
      expect(await live.createGroup(' Echipă '), true);
      await live.tick();
      expect(live.roomCreator(own), true);
      expect(await live.groupAction(own, 'accept'), false);
      await live.close();
      live = await boot();
      await live.tick();
      expect(attempts, hasLength(2));
      expect(attempts.last, attempts.first);
      expect(attempts.first['room'], isNot(own));
      incoming = event(accept, 'accept');
      acks = [invite];
      await live.tick();
      await live.tick();
      expect(sent, ['invite', 'invite', 'shared']);
      acks = [shared];
      await live.tick();
      expect(sent.last, 'join');
      expect(await live.groupAction(own, 'post', 'test'), false);
      acks = [join];
      await live.tick();
      expect(await live.groupAction(own, 'post', 'test', join), false);
      final parent = '7' * 64;
      incoming = {
        ...event(parent, 'post'),
        'text': 'Original',
        'name': 'Alice',
      };
      await live.tick();
      expect(await live.groupAction(own, 'post', 'test', parent), true);
      await live.tick();
      expect(live.entries.last['event']['parent'], parent);
      expect(sent.last, 'post');
      expect(await live.groupAction(own, 'closed'), false);
      acks = [post];
      await live.tick();
      expect(await live.groupAction(own, 'closed'), true);
      expect(await live.groupAction(own, 'post', 'late'), false);
      await live.tick();
      expect(sent.last, 'closed');
      acks = ['6' * 64];
      await live.tick();
      expect(live.entries.last['pending'], false);
      await live.close();
    },
  );
  test(
    'private group consent, membership ACK, isolated history and closure',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      Map data = {'author': peer, 'auto': true, 'entries': []};
      final sent = <String>[];
      final accept = '1' * 64,
          shared = '2' * 64,
          join = '3' * 64,
          post = '4' * 64,
          closed = '5' * 64;
      final ids = {'accept': accept, 'join': join, 'post': post};
      Map event(String id, String kind) => {
        'id': id,
        'kind': kind,
        'room': own,
        'time': 1,
      };
      Map? incoming = event(slot, 'invite');
      var acks = <String>[];
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            if (sent.isNotEmpty) {
              expect(call.arguments['history'], hasLength(5));
            }
            return 'handle';
          case 'briarPoll':
            final e = incoming;
            incoming = null;
            return {
              'ready': true,
              'privateGroups': true,
              'author': peer,
              'mid': e?['id'] ?? '',
              'text': '',
              'acks': acks,
              'event': ?e,
            };
          case 'briarGroup':
            final kind = call.arguments['kind'] as String;
            sent.add(kind);
            return event(ids[kind]!, kind);
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      Future<BriarWindow> boot() async {
        final w = BriarWindow(slot, () => true, () async => data, (m) async {
          data = jsonDecode(jsonEncode(m)) as Map;
        });
        await w.restore();
        return w;
      }

      var live = await boot();
      await live.tick();
      expect(sent, isEmpty);
      expect(await live.groupAction(own, 'post', 'test'), false);
      expect(await live.groupAction(own, 'accept'), true);
      await live.tick();
      expect(sent, ['accept']);
      acks = [accept];
      incoming = event(shared, 'shared');
      await live.tick();
      expect(sent, ['accept', 'join']);
      expect(await live.groupAction(own, 'post', 'test'), false);
      acks = [join];
      await live.tick();
      expect(await live.groupAction(own, 'post', 'test'), true);
      await live.tick();
      acks = [post];
      await live.tick();
      expect(sent, ['accept', 'join', 'post']);
      expect(live.shareable, 0);
      await live.close();
      live = await boot();
      expect(await live.groupAction(own, 'post', 'unconfirmed'), true);
      incoming = event(closed, 'closed');
      await live.tick();
      expect(live.roomOpen(own), false);
      expect(
        live.entries.where((e) => e['cancelled'] == true).single['text'],
        'unconfirmed',
      );
      expect(await live.groupAction(own, 'post', 'test'), false);
      expect(sent, hasLength(3));
      await live.close();
    },
  );
  test(
    'Briar 1 MiB reverse order, duplicate, restart and digest rejection',
    () {
      final bytes = Uint8List.fromList(
        List.generate(BriarChunks.limit, (i) => i % 251),
      );
      final out = BriarChunks.outgoing(bytes, 1);
      var row = BriarChunks.receive([], BriarChunks.frame(out, 34), slot);
      expect(() => BriarChunks.assemble(row), throwsFormatException);
      for (int i = 34; i > 0; i--) {
        row = BriarChunks.receive(
          [jsonDecode(jsonEncode(row)) as Map],
          BriarChunks.frame(out, i),
          peer,
        );
      }
      expect(row['done'], hasLength(34));
      final bad = BriarChunks.frame(out, 0)..[54] = 255;
      expect(() => BriarChunks.receive([row], bad, own), throwsFormatException);
      row = BriarChunks.receive([row], BriarChunks.frame(out, 0), own);
      expect(BriarChunks.assemble(row), bytes);
      expect(
        () => BriarChunks.outgoing(Uint8List(BriarChunks.limit + 1), 1),
        throwsFormatException,
      );
    },
  );

  test(
    'Briar commits verified receipts even if simultaneous inbox is full',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      final rows = <Map>[
        {'mid': slot, 'out': true, 'pending': true, 'timer': 60000, 'stamp': 4},
        {
          'file': 'file',
          'out': true,
          'ids': {'0': own},
          'done': <int>[],
        },
        for (var i = 0; i < 254; i++) {'out': false, 'text': 'history'},
      ];
      Map data = {'author': peer, 'auto': true, 'entries': rows};
      final saved = <String>[];
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            return 'handle';
          case 'briarPoll':
            saved.add(call.arguments['saved'] as String);
            return {
              'author': peer,
              'ready': true,
              'mid': peer,
              'text': 'new',
              'acks': [slot, own],
              'ackThrough': 2,
            };
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      final live = BriarWindow(slot, () => true, () async => data, (m) async {
        data = jsonDecode(jsonEncode(m)) as Map;
      })..now = () => 1000;
      await live.restore();
      await live.tick();
      expect(live.issue, 'full');
      expect(data['entries'][0]['pending'], false);
      expect(data['entries'][0]['expires'], 61000);
      expect(data['entries'][1]['done'], [0]);
      expect(data['entries'], hasLength(256));
      expect(saved, ['']);
      await live.close();
    },
  );

  for (final pause in [false, true]) {
    test(
      'Briar chunk resume requires renewed support and skips persistent ACKs pause=$pause',
      () async {
        const bridge = MethodChannel('messenger/peerRoutes');
        Map data = {'author': peer, 'auto': true, 'entries': []};
        final sent = <int>[];
        var allow = false;
        var acks = <int>[];
        String id(int i) => i.toRadixString(16).padLeft(64, '0');
        binary.setMockMethodCallHandler(bridge, (call) async {
          switch (call.method) {
            case 'briarStart':
              return 'handle';
            case 'briarPoll':
              return {
                'ready': true,
                'author': peer,
                'minor': 3,
                'chunks': allow,
                'acks': acks.map(id).toList(),
                'mid': '',
              };
            case 'briarChunk':
              final i = ByteData.sublistView(
                call.arguments['data'] as Uint8List,
              ).getUint16(52);
              sent.add(i);
              return id(i);
            case 'briarClose':
              return true;
            default:
              fail(call.method);
          }
        });
        addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
        Future<BriarWindow> boot() async {
          final w = BriarWindow(slot, () => true, () async => data, (m) async {
            data = jsonDecode(jsonEncode(m)) as Map;
          });
          await w.restore();
          return w;
        }

        var live = await boot();
        await live.tick();
        final bytes = Uint8List(200000);
        expect(await live.send('', bytes: bytes), false);
        allow = true;
        await live.tick();
        expect(await live.send('', bytes: bytes), true);
        await live.tick();
        expect(sent, [0, 1, 2, 3]);
        acks = [0, 1];
        await live.tick();
        expect(sent, [0, 1, 2, 3, 4, 5]);
        final transfer = live.entries.single['file'] as String;
        if (pause) {
          expect(await live.pauseFile(transfer, true), true);
          acks = [2];
          await live.tick();
          expect(sent, [0, 1, 2, 3, 4, 5]);
        }
        await live.close();
        sent.clear();
        allow = false;
        acks = [];
        live = await boot();
        await live.tick();
        expect(sent, isEmpty);
        allow = true;
        await live.tick();
        if (pause) {
          expect(sent, isEmpty);
          expect(live.entries.single['paused'], true);
          expect(await live.pauseFile(transfer, false), true);
          await live.tick();
        }
        expect(sent, pause ? [3, 4, 5, 6] : [2, 3, 4, 5]);
        acks = [2, 3, 4, 5];
        await live.tick();
        expect(sent, pause ? [3, 4, 5, 6] : [2, 3, 4, 5, 6]);
        acks = [6];
        await live.tick();
        expect(live.entries.single['done'], hasLength(7));
        expect(await live.pauseFile(transfer, true), false);
        await live.close();
      },
    );
  }
  test('Maximum Privacy only admits a ready isolated onion transport', () {
    for (var flags = 0; flags < 32; flags++) {
      expect(
        privateTransportAllowed(
          maximum: flags & 1 != 0,
          torSmp: flags & 2 != 0,
          onion: flags & 4 != 0,
          ready: flags & 8 != 0,
          viaTor: flags & 16 != 0,
        ),
        [0, 4, 8, 12, 31].contains(flags),
        reason: 'flags $flags',
      );
    }
  });
  setUp(() {
    calls.clear();
    binary.setMockMethodCallHandler(channel, (message) async {
      calls.add(message);
      return switch (message.method) {
        'public' => own,
        'open' => 'handle',
        'read' => [frame],
        'close' => null,
        _ => true,
      };
    });
  });
  tearDown(() => binary.setMockMethodCallHandler(channel, null));
  testWidgets('a stalled Nostr open releases its late handle', (tester) async {
    final pending = Completer<String>();
    binary.setMockMethodCallHandler(channel, (message) async {
      calls.add(message);
      if (message.method == 'open') return pending.future;
      return null;
    });
    final expired = expectLater(
      NativeNostr.open(slot, own, 'wss://relay.invalid', peer, false),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(seconds: 21));
    await expired;
    pending.complete('late');
    await tester.pump();
    expect(calls.last.method, 'close');
    expect(calls.last.arguments['handle'], 'late');
  });
  test('multiple authorized relays use one native mailbox', () async {
    final route = await NativeNostr.open(
      slot,
      own,
      'wss://one ; wss://two',
      peer,
      true,
    );
    expect(calls.single.arguments['relay'], 'wss://one;wss://two');
    route.close();
  });
  for (final stage in ['load', 'start', 'poll', 'connected']) {
    test(
      'Briar handover during initial pairing at $stage never replays invitation',
      () async {
        const bridge = MethodChannel('messenger/peerRoutes');
        final entered = Completer<void>();
        final released = Completer<void>();
        Future<void> waitAt(String point) async {
          if (stage != point) return;
          entered.complete();
          await released.future;
        }

        final calls = <String>[];
        binary.setMockMethodCallHandler(bridge, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'briarStart':
              await waitAt('start');
              return 'old';
            case 'briarPoll':
              await waitAt('poll');
              return {
                'author': peer,
                'ready': true,
                'resumable': true,
                'mid': '',
              };
            case 'briarClose':
              expect(call.arguments['handle'], 'old');
              return true;
            default:
              fail(call.method);
          }
        });
        addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
        final live = BriarWindow(slot, () => true, () async {
          await waitAt('load');
          return {};
        }, (_) async => fail('stale author persisted'));
        addTearDown(live.close);
        Future<void> pair() async {
          await live.start('mine', 'theirs', false);
          await waitAt('connected');
          await live.tick();
        }

        final pairing = pair();
        await entered.future;
        live.networkChanged();
        released.complete();
        if (stage == 'load' || stage == 'start') {
          await expectLater(pairing, throwsStateError);
        } else {
          await pairing;
        }
        await live.tick();
        expect(live.connected, isFalse);
        expect(live.automatic, isFalse);
        expect(live.author, isEmpty);
        expect(calls, [
          if (stage != 'load') 'briarStart',
          if (stage == 'poll') 'briarPoll',
          if (stage != 'load') 'briarClose',
        ]);
      },
    );
  }

  test(
    'Bramble discards a late resume after handover and immediately retries',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      final first = Completer<String>();
      final entered = Completer<void>();
      var starts = 0;
      final closed = <String>[];
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            if (++starts == 1) {
              entered.complete();
              return first.future;
            }
            return 'new';
          case 'briarPoll':
            return {
              'ready': true,
              'author': peer,
              'envelopes': true,
              'mid': '',
              'acks': [],
            };
          case 'briarClose':
            closed.add(call.arguments['handle'] as String);
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      final live = BriarWindow(
        slot,
        () => true,
        () async => {'author': peer, 'auto': true, 'entries': []},
        (_) async {},
      );
      await live.restore();
      final pending = live.tick();
      await entered.future;
      live.networkChanged();
      first.complete('stale');
      await pending;
      expect(closed, ['stale']);
      expect(live.canRelay, isFalse);
      await live.tick();
      expect(live.canRelay, isTrue);
      await live.close();
      expect(closed, ['stale', 'new']);
    },
  );
  test('native mailbox does not contact unknown endpoints or itself', () async {
    for (final url in [
      'http://example.org',
      'wss://one;http://two',
      'wss://one;wss://one',
      'wss://one;wss://two;wss://three;wss://four',
      'wss://one;',
      'wss://one:65536',
      'ws://example.org',
      'wss://user@host',
      'wss://host?q=token',
      'wss://host#fragment',
    ]) {
      await expectLater(
        NativeNostr.open(slot, own, url, peer, false),
        throwsFormatException,
      );
    }
    await expectLater(
      NativeNostr.open(slot, own, 'wss://relay.invalid', own, true),
      throwsFormatException,
    );
    expect(calls, isEmpty);
  });
  test(
    'opaque native handle, deferred inbox, consumed inbox, revocation',
    () async {
      expect(await NativeNostr.publicKey(slot), own);
      final route = await NativeNostr.open(
        slot,
        own,
        'wss://relay.invalid',
        peer,
        false,
      );
      expect(calls.last.arguments['auth'], isFalse);
      expect(await route.submit(frame, () => true), PrivateRoute.nostr);
      expect(calls.last.arguments, {'frame': frame, 'handle': 'handle'});
      await route.read(PrivateRoute.nostr, () => true, (data) async => false);
      expect(calls.last.method, 'defer');
      await route.read(PrivateRoute.nostr, () => true, (data) async {
        expect(data, frame);
        return true;
      });
      expect(calls.last.method, 'consume');
      expect(calls.last.arguments['digest'], hasLength(64));
      route.close();
      expect(await route.submit(frame, () => true), isNull);
      expect(calls.last.method, 'close');
    },
  );

  test(
    'Briar handshake test is isolated from delivery and contact pairing',
    () async {
      const channel = MethodChannel('messenger/peerRoutes');
      final mine = 'briar://${'a' * 53}';
      final other = 'briar://${'b' * 53}';
      binary.setMockMethodCallHandler(channel, (request) async {
        calls.add(request);
        return request.method == 'briarLink' ? mine : true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      expect(await NativeNostr.briarProbe(slot), mine);
      await expectLater(
        NativeNostr.briarProbe(slot, own: mine, peer: mine),
        throwsFormatException,
      );
      await expectLater(
        NativeNostr.briarProbe(slot, own: mine, peer: 'https://example.org'),
        throwsFormatException,
      );
      await NativeNostr.briarProbe(slot, own: mine, peer: other, listen: true);
      expect(calls.map((r) => r.method), ['briarLink', 'briarCheck']);
      expect(calls.last.arguments['listen'], true);
      expect(calls.last.arguments['tor'], true);
    },
  );

  test(
    'Briar persists before ACK, deduplicates and stops on author change',
    () async {
      const channel = MethodChannel('messenger/peerRoutes');
      final events = <String>[];
      Map history = {};
      var author = peer;
      var fail = true;
      binary.setMockMethodCallHandler(channel, (request) async {
        if (request.method == 'briarStart') return 'handle';
        if (request.method == 'briarPoll') {
          events.add(request.arguments['saved'] as String);
          return {
            'ready': true,
            'author': author,
            'mid': own,
            'text': 'Bună',
            'ended': false,
          };
        }
        return null;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      final live = BriarWindow(slot, () => true, () async => history, (
        value,
      ) async {
        if (fail && (value['entries'] as List).isNotEmpty) {
          throw StateError('disk');
        }
        history = value;
      });
      await live.start('mine', 'other', false);
      await expectLater(live.poll(), throwsStateError);
      expect(events, ['']);
      fail = false;
      await live.poll();
      await live.poll();
      expect(events, ['', '', own]);
      expect(history['entries'], hasLength(1));
      author = slot;
      await expectLater(live.poll(), throwsStateError);
      expect(history['author'], peer);
      await live.close();
    },
  );

  test(
    'Briar restart preserves queue, exact retries, ACKs and pause',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      Map data = {
        'author': peer,
        'entries': [
          {'mid': slot, 'out': true, 'text': 'old'},
        ],
      };
      var online = false, ack = false, missing = false;
      final stamps = <int>[];
      var starts = 0;
      binary.setMockMethodCallHandler(bridge, (call) async {
        expect(online, isTrue);
        switch (call.method) {
          case 'briarStart':
            expect(call.arguments['resume'], true);
            expect(call.arguments['expected'], peer);
            starts++;
            if (missing) throw PlatformException(code: 'pairingRequired');
            return 'handle';
          case 'briarPoll':
            return {
              'ready': true,
              'author': peer,
              'mid': '',
              'acks': [if (ack) own],
              'ended': ack,
            };
          case 'briarText':
            expect(call.arguments['text'], 'nou');
            stamps.add(call.arguments['stamp'] as int);
            return own;
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      Future<BriarWindow> boot() async {
        final live = BriarWindow(slot, () => true, () async => data, (
          value,
        ) async {
          data = value;
        })..network = () => online;
        await live.restore();
        return live;
      }

      var live = await boot();
      expect(live.entries.single['text'], 'old');
      expect(live.automatic, false);
      await live.setAutomatic(true);
      expect(await live.send('nou'), true);
      await live.tick();
      expect(starts, 0);
      await live.close();
      online = true;
      for (var i = 0; i < 2; i++) {
        live = await boot();
        await live.tick();
        await live.tick();
        expect(stamps.length, i + 1);
        expect(live.entries.last['pending'], true);
        if (i == 0) await live.close();
      }
      expect(stamps.first, stamps.last);
      ack = true;
      await live.tick();
      await live.close();
      live = await boot();
      await live.tick();
      expect(live.entries.last['pending'], false);
      expect(stamps, hasLength(2));
      await live.setAutomatic(false);
      await live.close();
      live = await boot();
      await live.tick();
      expect(starts, 3);
      await live.setAutomatic(true);
      missing = true;
      await live.tick();
      expect(live.issue, 'pairing');
      expect(live.automatic, false);
      expect(live.entries, hasLength(2));
      await live.close();
    },
  );

  test(
    'BSP sync offers only consented, reproducible sent texts and forgets consent on disconnect',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      final rows = [
        {'mid': slot, 'out': false, 'text': 'theirs'},
        {'mid': 'e' * 64, 'out': true, 'text': 'legacy'},
        {
          'mid': own,
          'stamp': 123,
          'out': true,
          'pending': false,
          'text': 'ours',
        },
      ];
      var offered = 0, online = true, ack = false;
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            expect(call.arguments['known'], [slot]);
            return 'handle';
          case 'briarPoll':
            return {
              'ready': true,
              'author': peer,
              'mid': '',
              'acks': [if (ack) own],
            };
          case 'briarOffer':
            expect(call.arguments['text'], 'ours');
            expect(call.arguments['stamp'], 123);
            expect(call.arguments['mid'], own);
            offered++;
            return own;
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      final live = BriarWindow(
        slot,
        () => true,
        () async => {'author': peer, 'auto': true, 'entries': rows},
        (value) async => fail('history changed'),
      )..network = () => online;
      await live.restore();
      expect(live.offerHistory, throwsStateError);
      await live.tick();
      expect(offered, 0);
      expect(live.shareable, 1);
      live.offerHistory();
      await live.tick();
      expect(offered, 1);
      await live.tick();
      expect(offered, 1);
      ack = true;
      await live.tick();
      expect(live.offersLeft, 0);
      live.offerHistory();
      online = false;
      await live.tick();
      online = true;
      await live.tick();
      expect(offered, 1);
      expect(live.offersLeft, 0);
      await live.close();
    },
  );

  test(
    'Briar pauses without closing during optional Tor verification',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      final calls = <String>[];
      binary.setMockMethodCallHandler(bridge, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'briarStart':
            return 'handle';
          case 'briarPoll':
            return {'ready': true, 'author': peer, 'mid': ''};
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      var online = true, checking = false;
      final live = BriarWindow(
        slot,
        () => true,
        () async => {'author': peer, 'auto': true, 'entries': []},
        (_) async {},
      )..network = () => online;
      live.checkingTor = () => checking;
      await live.restore();
      await live.tick();
      expect(live.connected, isTrue);
      online = false;
      checking = true;
      await live.tick();
      expect(live.connected, isTrue);
      expect(calls, ['briarStart', 'briarPoll']);
      online = true;
      checking = false;
      await live.tick();
      expect(calls, ['briarStart', 'briarPoll', 'briarPoll']);
      online = false;
      await live.tick();
      expect(live.connected, isFalse);
      expect(calls.last, 'briarClose');
      await live.close();
    },
  );

  test('Briar reduced JPEG fits one BSP attachment', () {
    final src = img.Image(width: 850, height: 800);
    for (final p in src) {
      p.setRgb(p.x % 251, p.y % 243, p.x * p.y % 255);
    }
    final bytes = briarPhoto(img.encodePng(src));
    expect(bytes.length, lessThanOrEqualTo(briarPartLimit));
    expect(briarPreviewAllowed(bytes), true);
    final incoming = Uint8List(32740)..setAll(0, bytes);
    expect(briarPreviewAllowed(incoming), true);
    expect(briarPreviewAllowed(Uint8List(32769)..setAll(0, bytes)), false);
    expect(briarPreviewAllowed(Uint8List(35000)), false);
    expect(briarPreviewAllowed(Uint8List.fromList([0, 1, 2])), false);
  });

  test('Briar never acknowledges unsaved or conflicting photo parts', () async {
    const bridge = MethodChannel('messenger/peerRoutes');
    var attempts = 0, writes = 0;
    binary.setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'briarStart':
          expect(call.arguments['known'], isEmpty);
          attempts++;
          return 'handle';
        case 'briarPoll':
          expect(call.arguments['saved'], '');
          return {
            'ready': true,
            'author': peer,
            'mid': slot,
            'text': '',
            'parts': [
              {
                'id': attempts == 1 ? slot : own,
                'type': 'image/jpeg',
                'data': Uint8List(3),
              },
            ],
          };
        case 'briarClose':
          return true;
        default:
          fail(call.method);
      }
    });
    addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
    final live = BriarWindow(
      slot,
      () => true,
      () async => {'author': peer, 'auto': true, 'entries': []},
      (value) async {
        writes++;
        throw StateError('disk');
      },
    );
    await live.restore();
    for (final issue in ['part id', 'disk', 'disk']) {
      live.networkChanged();
      await live.tick();
      expect(live.issue, issue);
      expect(live.entries, isEmpty);
    }
    expect(writes, 2);
    await live.close();
  });

  test(
    'Briar media, restart, expiry and Tor handover never downgrade',
    () async {
      const bridge = MethodChannel('messenger/peerRoutes');
      Map data = {'author': peer, 'auto': true, 'entries': []};
      var time = 1000000, starts = 0, sends = 0, version = 0;
      var ack = false, inbound = false;
      final bytes = Uint8List.fromList([1, 2, 3]);
      binary.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'briarStart':
            expect(call.arguments['tor'], true);
            expect(
              call.arguments['known'],
              unorderedEquals(inbound ? [slot, peer] : []),
            );
            starts++;
            return 'handle';
          case 'briarPoll':
            return {
              'ready': true,
              'author': peer,
              'minor': version,
              'mid': inbound ? slot : '',
              'text': 'received',
              'timer': 60000,
              'parts': [
                {'id': peer, 'type': 'image/jpeg', 'data': bytes},
              ],
              'acks': [if (ack) own],
            };
          case 'briarText':
            expect(call.arguments['timer'], 60000);
            expect(call.arguments['data'], bytes);
            sends++;
            return own;
          case 'briarClose':
            return true;
          default:
            fail(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(bridge, null));
      Future<BriarWindow> boot() async {
        final live = BriarWindow(slot, () => true, () async => data, (
          value,
        ) async {
          data = jsonDecode(jsonEncode(value)) as Map;
        })..now = () => time;
        await live.restore();
        return live;
      }

      var live = await boot();
      await live.tick();
      expect(await live.send('no downgrade', timer: 60000), false);
      version = 3;
      await live.tick();
      expect(await live.send('', bytes: Uint8List(32669)), false);
      expect(await live.send('timer', timer: 59999), false);
      expect(
        await live.send(
          'photo',
          bytes: bytes,
          type: 'image/jpeg',
          timer: 60000,
        ),
        true,
      );
      await live.tick();
      expect(sends, 1);
      expect(live.entries.first['expires'], null);
      live.networkChanged();
      await live.tick();
      await live.tick();
      expect(starts, 2);
      expect(sends, 2);
      inbound = ack = true;
      await live.tick();
      expect(live.entries.length, 2);
      expect(live.entries.last['parts'][0]['data'], base64Encode(bytes));
      expect(live.shareable, 0);
      await live.close();
      // Restart before the next poll can acknowledge the durable photo.
      live = await boot();
      await live.tick();
      expect(starts, 3);
      expect(live.entries.length, 2);
      expect(live.entries.last['parts'][0]['id'], peer);
      await live.close();
      time += 60001;
      live = await boot();
      expect(live.entries, isEmpty);
      expect(data['entries'], isEmpty);
      expect(data['expired'], unorderedEquals([slot, peer]));
      await live.tick();
      expect(starts, 4);
      expect(live.entries, isEmpty);
      await live.close();
    },
  );

  test('native peer fallback, receipt route and cancellation', () async {
    const peerChannel = MethodChannel('messenger/peerRoutes');
    binary.setMockMethodCallHandler(peerChannel, (message) async {
      calls.add(message);
      final name = message.arguments['route'];
      if (message.method == 'send' && name == 'briar') {
        throw PlatformException(code: 'offline');
      }
      return switch (message.method) {
        'open' => name,
        'close' => null,
        _ => true,
      };
    });
    addTearDown(() => binary.setMockMethodCallHandler(peerChannel, null));
    await expectLater(
      NativeNostr.pair(slot, PrivateRoute.session, own, peer, ''),
      throwsFormatException,
    );
    await expectLater(
      NativeNostr.pair(slot, PrivateRoute.briar, own, own, '192.168.1.1'),
      throwsFormatException,
    );
    expect(calls, isEmpty);
    final onion = 'a' * 56;
    await expectLater(
      NativeNostr.pair(slot, PrivateRoute.briar, own, peer, '192.168.1.1'),
      throwsFormatException,
    );
    await expectLater(
      NativeNostr.pair(
        slot,
        PrivateRoute.briar,
        '$own.$own.$onion',
        '$peer.$peer.$onion',
        '192.168.1.1',
        tor: true,
      ),
      throwsFormatException,
    );
    final isolated = NativeRouteSet(
      await NativeNostr.pair(
        slot,
        PrivateRoute.briar,
        '$own.$own.$onion',
        '$peer.$peer.${'b' * 56}',
        '',
        tor: true,
      ),
    );
    expect(calls.last.arguments['tor'], true);
    expect(isolated.viaTor, true);
    await expectLater(
      NativeNostr.pair(
        slot,
        PrivateRoute.session,
        '05$own',
        '05$peer',
        '$peer:$own',
      ),
      throwsFormatException,
    );
    final direct = await NativeNostr.open(
      slot,
      own,
      'wss://relay.invalid',
      peer,
      false,
    );
    expect(() => isolated.add(direct), throwsStateError);
    isolated.add(direct, optionalOnion: true);
    expect(isolated.usesTor(PrivateRoute.briar), isTrue);
    expect(isolated.usesTor(PrivateRoute.nostr), isFalse);
    expect(isolated.viaTor, isFalse);
    direct.close();
    isolated.close();
    calls.clear();
    final link = NativeRouteSet(
      await NativeNostr.pair(
        slot,
        PrivateRoute.briar,
        '$own.$own',
        '$peer.$peer',
        '192.168.1.1',
      ),
    );
    link.add(
      await NativeNostr.open(slot, own, 'wss://relay.invalid', peer, false),
    );
    expect(await link.submit(frame, () => true), PrivateRoute.nostr);
    expect(
      calls.where((m) => m.method == 'send').map((m) => m.arguments['route']),
      ['briar', null],
    );
    expect(
      await link.submit(frame, () => true, reply: PrivateRoute.nostr),
      PrivateRoute.nostr,
    );
    link.remove(PrivateRoute.nostr);
    expect(link.routes, [PrivateRoute.briar]);
    expect(
      await link.submit(frame, () => true, reply: PrivateRoute.nostr),
      isNull,
    );
    link.close();
    expect(await link.submit(frame, () => true), isNull);
    expect(calls.where((m) => m.method == 'close'), hasLength(2));
  });
}
