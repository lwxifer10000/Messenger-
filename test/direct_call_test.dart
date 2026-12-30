import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/core/direct_call.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const ca = MethodChannel('direct-test/a'),
      cb = MethodChannel('direct-test/b');
  late DirectCall a, b;
  late List<MethodCall> ma, mb;
  late List<String> events;
  var dropAck = false;
  late List<Uint8List> ciphertexts;
  int seqA = 0, seqB = 0;
  void setupPeers({
    bool deferred = false,
    bool resumable = false,
    bool lan = true,
    Map<String, Object> settings = const {},
  }) {
    ma = [];
    mb = [];
    events = [];
    ciphertexts = [];
    seqA = seqB = 0;
    dropAck = false;
    final key = importCallKey(Uint8List(32)), id = Uint8List(8);
    Future<bool> wire(Uint8List packet, bool fromA) async {
      final role = fromA ? 2 : 3;
      final encrypted = await sealFrame(
        key,
        id,
        role,
        fromA ? seqA++ : seqB++,
        packet,
      );
      if (fromA) ciphertexts.add(encrypted);
      final opened = await openFrame(key, id, role, encrypted);
      if (!fromA && dropAck) {
        dropAck = false;
        return false;
      }
      return (fromA ? b : a).receive(opened.seq, opened.plain);
    }

    for (final channel in [ca, cb]) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        c,
      ) async {
        (channel == ca ? ma : mb).add(c);
        return true;
      });
    }
    a = DirectCall(
      config: DirectConfig(lan: lan, ice: settings),
      localOnDemand: deferred,
      token: 'one',
      caller: true,
      send: (p) => wire(p, true),
      event: (n, d) => events.add(n),
      channel: ca,
      canResume: () => resumable,
    );
    b = DirectCall(
      config: DirectConfig(lan: lan, ice: settings),
      localOnDemand: deferred,
      token: 'one',
      caller: false,
      send: (p) => wire(p, false),
      event: (n, d) => events.add(n),
      channel: cb,
    );
  }

  setUp(() => setupPeers());
  tearDown(() {
    a.close();
    b.close();
    for (final channel in [ca, cb]) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });

  Future<Object?> signal(DirectCall side, int kind, {List<Uint8List>? parts}) =>
      side.onNative(
        MethodCall('signal', {
          'token': 'one',
          'data': {
            'kind': kind,
            'id': -340567899876543,
            'parts':
                parts ??
                [
                  Uint8List.fromList([34, 2, 7, 9]),
                ],
          },
        }),
      );

  test(
    'signed 64-bit identifiers and opaque updates survive binary framing',
    () {
      for (final id in [0, -1, 0x7fffffffffffffff, -0x8000000000000000]) {
        final original = DirectPacket(2, 2, id, [Uint8List(16384)]);
        final result = DirectPacket.read(original.encode())!;
        expect((result.kind, result.serial, result.id), (2, 2, id));
        expect(result.parts, original.parts);
      }
    },
  );

  test(
    'local media never receives TURN credentials and internet route reports are typed',
    () async {
      const options = {
        'server': 'turn.example.org:5349',
        'user': 'alice',
        'password': 'secret',
        'relayOnly': true,
      };
      setupPeers(settings: options);
      await a.start();
      expect(
        ma.single.arguments.keys,
        unorderedEquals(['token', 'caller', 'lan']),
      );
      a.close();
      b.close();
      setupPeers(lan: false, settings: options);
      await a.start();
      expect(ma.single.arguments, {
        'token': 'one',
        'caller': true,
        'lan': false,
        ...options,
      });
      expect(
        await a.onNative(
          const MethodCall('viaTurn', {'token': 'one', 'data': 1}),
        ),
        false,
      );
      expect(
        await a.onNative(
          const MethodCall('viaTurn', {'token': 'one', 'data': true}),
        ),
        true,
      );
      expect(events, ['viaTurn']);
    },
  );

  test('malformed messages are rejected before reaching JNI', () {
    final packet = DirectPacket(1, 1, 1, [Uint8List(19)]).encode();
    for (var i = 0; i < packet.length; i++) {
      expect(DirectPacket.read(packet.sublist(0, i)), isNull);
    }
    expect(DirectPacket.read(packet..[0] = 255), isNull);
    expect(
      () => DirectPacket(1, 2, 3, [Uint8List(1), Uint8List(1)]).encode(),
      throwsFormatException,
    );
    expect(
      () => DirectPacket(1, 1, 1, [Uint8List(16385)]).encode(),
      throwsFormatException,
    );
    expect(
      () => DirectPacket(3, 1, 1, List.filled(33, Uint8List(2))).encode(),
      throwsFormatException,
    );
  });

  test(
    'local audio remains idle and a single callee request starts both sides',
    () async {
      setupPeers(deferred: true);
      for (var i = 0; i < 30; i++) {
        a.tick();
        b.tick();
      }
      expect(events, isEmpty);
      expect([...ma, ...mb], isEmpty);
      dropAck = true;
      await b.start();
      await Future<void>.delayed(Duration.zero);
      expect(a.started, isFalse);
      b.tick();
      for (var i = 0; !a.started && i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(a.started, isTrue);
      expect(await signal(a, 1), isTrue);
      expect(await signal(b, 2), isTrue);
      for (final messages in [ma, mb]) {
        expect(messages.where((c) => c.method == 'start'), hasLength(1));
        expect(messages.where((c) => c.method == 'camera'), isEmpty);
      }
      expect(events, isEmpty);
    },
  );

  test(
    'a valid offer wakes the idle peer without enabling its camera',
    () async {
      setupPeers(deferred: true);
      await a.start();
      expect(b.started, isFalse);
      expect(await signal(a, 1), isTrue);
      expect(mb.map((m) => m.method), ['start', 'signal']);
      expect(events, isEmpty);
    },
  );

  test(
    'encrypted offer and answer are acknowledged once with fresh nonces on retry',
    () async {
      await b.start();
      await a.start();
      dropAck = true;
      expect(await signal(a, 1), true);
      expect(ciphertexts.length, 2);
      expect(ciphertexts.first, isNot(equals(ciphertexts.last)));
      expect(mb.where((c) => c.method == 'signal'), hasLength(1));
      expect(await signal(b, 2), true);
      expect(mb.last.arguments['id'], -340567899876543);
      expect(ma.first.arguments['lan'], true);
      expect(ma.first.arguments.containsKey('server'), false);
      expect(events, isEmpty);
    },
  );

  test(
    'LAN retries earlier, while a slow control link avoids duplicate ICE',
    () {
      final lan = DirectSignalTiming(lan: true);
      final wan = DirectSignalTiming(lan: false);
      expect(lan.wait(0).inMilliseconds, 160);
      expect(wan.wait(0).inMilliseconds, 450);
      lan.sample(20);
      wan.sample(420);
      expect(lan.wait(0).inMilliseconds, 140);
      expect(wan.wait(0).inMilliseconds, 1000);
      for (final timing in [lan, wan]) {
        final total = List.generate(
          5,
          timing.wait,
        ).fold(Duration.zero, (a, b) => a + b);
        expect(total.inMilliseconds, inInclusiveRange(3250, 5000));
      }
      for (int i = 0; i < 32; i++) {
        wan.sample(40);
      }
      expect(wan.wait(0).inMilliseconds, 350);
    },
  );

  test(
    'media adapter and upload notifications stay local to the current call',
    () async {
      await a.start();
      Future<Object?> notify(
        String name,
        Object? data, [
        String token = 'one',
      ]) => a.onNative(MethodCall(name, {'token': token, 'data': data}));
      expect(await notify('mediaRoute', 'mobile', 'stale'), false);
      expect(await notify('mediaRoute', '1.2.3.4'), false);
      expect(await notify('mediaRoute', 'wifi'), true);
      expect(await notify('uploadLimited', true), false);
      await notify('connected', null);
      expect(await notify('mediaRoute', 'mobile'), true);
      expect(await notify('uploadLimited', 1), false);
      expect(await notify('uploadLimited', true), true);
      expect(await notify('uploadLimited', false), true);
      expect(events, [
        'mediaRoute',
        'connected',
        'mediaRoute',
        'uploadLimited',
        'uploadLimited',
      ]);
      expect(ma.map((m) => m.method), ['start']);
      expect(ciphertexts, isEmpty);
      a.close();
      expect(await notify('mediaRoute', 'wifi'), false);
    },
  );

  test('declined, stale or out-of-order signals cannot enable media', () async {
    await b.start();
    expect(b.receive(5, DirectPacket(1, 2, 3, [Uint8List(3)]).encode()), false);
    expect(b.receive(6, DirectPacket(2, 1, 3, [Uint8List(3)]).encode()), false);
    expect(
      await b.onNative(const MethodCall('connected', {'token': 'old'})),
      false,
    );
    expect(await b.camera(true, true), false);
    expect(mb.map((m) => m.method), ['start']);
    b.close();
    expect(
      await b.onNative(const MethodCall('connected', {'token': 'one'})),
      false,
    );
    expect(events, isEmpty);
  });

  test(
    'a stalled handshake terminates and does not start the camera',
    () async {
      await a.start();
      for (var i = 0; i < 20; i++) {
        a.tick();
      }
      expect(a.closed, true);
      expect(events, ['failed']);
      expect(ma.any((c) => c.method == 'camera'), false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    },
  );

  test(
    'recoverable ICE failure does not send stop to the other camera',
    () async {
      setupPeers(resumable: true);
      await a.start();
      await b.start();
      await a.onNative(const MethodCall('connected', {'token': 'one'}));
      await a.onNative(
        const MethodCall('failed', {'token': 'one', 'data': 'ice'}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a.closed, true);
      expect(b.closed, false);
      expect(ciphertexts, isEmpty);
    },
  );

  test('only new encrypted heartbeats extend a connected session', () async {
    await a.start();
    await a.onNative(const MethodCall('connected', {'token': 'one'}));
    for (var n = 1; n < 9; n++) {
      a.tick();
      a.receive(50, Uint8List.fromList([directTag, 5]));
    }
    expect(a.closed, true);
    expect(events, ['connected', 'failed']);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  test(
    'Internet calls start without server details or camera consent',
    () async {
      final r = DirectCall(
        config: const DirectConfig(lan: false),
        token: 'relay',
        caller: true,
        channel: ca,
        send: (_) async => false,
        event: (_, _) {},
      );
      await r.start();
      expect(
        ma.single.arguments.keys,
        unorderedEquals(['token', 'caller', 'lan']),
      );
      await r.onNative(const MethodCall('connected', {'token': 'relay'}));
      expect(ma.length, 1);
      expect(await r.camera(true, false), true);
      expect(ma.last.arguments['front'], false);
      expect(ma.map((m) => m.method), ['start', 'camera']);
      expect(await r.camera(false, false), true);
      r.close();
      expect(await r.camera(true, false), false);
      expect(ma.last.method, 'end');
    },
  );

  testWidgets(
    'WebRTC stays on HD while the route varies and the lens switches',
    (tester) async {
      const permission = MethodChannel('messenger/callVideo');
      var requests = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(permission, (
        call,
      ) async {
        expect(call.method, 'permission');
        requests++;
        return true;
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          permission,
          null,
        ),
      );
      await a.start();
      await a.onNative(const MethodCall('connected', {'token': 'one'}));
      var quality = 1;
      final video = CallVideo(
        AndroidCallCamera(),
        (_) {},
        (_, _) async => true,
        () => quality,
        hd: true,
        speed: () => 400,
        media: a,
      );
      video.toggle();
      await tester.pump();
      for (final level in [3, 0, 1, 2, 0, 3]) {
        quality = level;
        video.tick(level);
        expect(video.captureLevel, 3);
      }
      const sample = {
        'texture': 6,
        'width': 1280,
        'height': 720,
        'self': true,
        'fps': 29,
      };
      video.directFrame(sample);
      final original = video.local.value;
      expect(original, isNotNull);
      expect(video.sentFps, 29);
      video.switchCamera();
      await tester.pump();
      expect(video.front, isFalse);
      expect(requests, 1);
      expect(video.local.value, same(original));
      expect(ma.map((c) => c.method), ['start', 'camera', 'camera']);
      expect(ma.last.arguments['on'], isTrue);
      expect(ma.last.arguments['front'], isFalse);
      video.dismissVideo();
      await tester.pump();
      expect(ma.last.arguments['on'], isFalse);
      video.directFrame(sample);
      video.switchCamera();
      expect(video.local.value, isNull);
      expect(video.sentFps, 0);
      expect(requests, 1);
      video.close();
    },
  );

  test(
    'remote portrait frames arrive upright and cannot start our camera',
    () async {
      await a.start();
      await a.onNative(const MethodCall('connected', {'token': 'one'}));
      final video = CallVideo(
        AndroidCallCamera(),
        (_) {},
        (_, _) async => true,
        () => 3,
        hd: true,
        speed: () => 10000,
        media: a,
      )..tick(3);
      const frame = {
        'texture': 42,
        'width': 720,
        'height': 1280,
        'fps': 28,
        'self': false,
      };
      video.directFrame(frame);
      expect(video.remote.value![2], 1);
      expect(video.receivedFps, 28);
      final original = video.remote.value;
      video.directFrame({...frame, 'fps': 30});
      expect(video.remote.value, same(original));
      expect(video.receivedFps, 30);
      video.directFrame({...frame, 'width': 360, 'height': 640});
      expect(video.remote.value, same(original));
      expect(video.receivedFps, 30);
      expect(surfaceTurns(video.remote.value!), 1);
      video.directFrame({...frame, 'width': 1080, 'height': 1920, 'fps': 60});
      expect(video.receivedFps, 60);
      expect(surfaceTurns(video.remote.value!), 1);
      video.directFrame({...frame, 'width': 1920, 'height': 1080, 'fps': 57});
      expect(video.receivedFps, 57);
      expect(surfaceTurns(video.remote.value!), 0);
      video.directFrame({...frame, 'width': 3840, 'height': 2160});
      expect(video.receivedFps, 57);
      video.directFrame(frame);
      expect(video.receivedFps, 28);
      expect(surfaceTurns(video.remote.value!), 1);
      expect(
        video.receive(88, Uint8List.fromList([1, 255, 216, 2, 255, 217])),
        false,
      );
      video.directFrame({...frame, 'self': true});
      expect(video.local.value, isNull);
      expect(ma.map((m) => m.method), ['start']);
      video.dismissVideo();
      video.directFrame(frame);
      expect(video.remote.value, isNull);
      video.close();
    },
  );
}
