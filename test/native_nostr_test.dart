import 'dart:convert';
import 'package:image/image.dart' as img;
import 'package:ripplo/util/briar_photo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/private_routes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('messenger/nativeRoutes');
  final binary =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final slot = 'a' * 64, own = 'b' * 64, peer = 'c' * 64;
  final calls = <MethodCall>[];
  final frame = Uint8List.fromList([1, 4, 7]);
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
  test('native mailbox does not contact unknown endpoints or itself', () async {
    for (final url in [
      'http://example.org',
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

  test('Briar reduced JPEG fits one BSP attachment', () {
    final src = img.Image(width: 850, height: 800);
    for (final p in src) {
      p.setRgb(p.x % 251, p.y % 243, p.x * p.y % 255);
    }
    final bytes = briarPhoto(img.encodePng(src));
    expect(bytes.length, lessThanOrEqualTo(briarPartLimit));
    expect(briarPreviewAllowed(bytes), true);
    expect(briarPreviewAllowed(Uint8List(35000)), false);
    expect(briarPreviewAllowed(Uint8List.fromList([0, 1, 2])), false);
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
                {'type': 'image/jpeg', 'data': bytes},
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
      time += 60001;
      live = await boot();
      expect(live.entries, isEmpty);
      expect(data['entries'], isEmpty);
      await live.tick();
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
    final direct = await NativeNostr.pair(
      slot,
      PrivateRoute.session,
      '05$own',
      '05$peer',
      '$peer:$own',
    );
    expect(calls.last.arguments['guard'], '$peer:$own');
    expect(() => isolated.add(direct), throwsStateError);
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
      await NativeNostr.pair(
        slot,
        PrivateRoute.session,
        '05$own',
        '05$peer',
        '',
      ),
    );
    link.add(
      await NativeNostr.open(slot, own, 'wss://relay.invalid', peer, false),
    );
    expect(await link.submit(frame, () => true), PrivateRoute.session);
    expect(
      calls.where((m) => m.method == 'send').map((m) => m.arguments['route']),
      ['briar', 'session'],
    );
    expect(
      await link.submit(frame, () => true, reply: PrivateRoute.nostr),
      PrivateRoute.nostr,
    );
    link.close();
    expect(await link.submit(frame, () => true), isNull);
    expect(calls.where((m) => m.method == 'close'), hasLength(3));
  });
}
