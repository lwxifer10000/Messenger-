import 'dart:async';
import 'dart:convert' as convert;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show MethodCall,StandardMethodCodec;
import 'package:ripplo/core/direct_document.dart';
import 'package:image/image.dart' as img;
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/util/js_compat.dart' as js;
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/mesh/mqtt_relay.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show RelayCallAlerts;

import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show Bus, StableMesh;
import 'support/fixtures.dart' show fixturePng;

import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/simplex/chat.dart';
import 'simplex_test.dart' show Mailbox;

class _LoopRtc implements RtcLink {
  late _LoopRtc other;
  late void Function(Uint8List) receive;
  late void Function(bool) connection;
  bool started = false, closed = false, reject = false, opened = false;
  RtcOptions? options;
  final sent = <Uint8List>[];
  static const sdp =
      'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 127.0.0.1 10001 typ host\r\n';

  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) state,
  ) async {
    options = config;
    started = true;
    receive = packet;
    connection = state;
    if (reject) throw StateError('unreachable');
    return sdp;
  }

  @override
  Future<void> answer(String description) async {
    expect(description, sdp);
    opened = other.opened = true;
    connection(true);
    other.connection(true);
  }

  @override
  Future<bool> send(Uint8List frame) async {
    if (closed || other.closed) return false;
    sent.add(frame);
    other.receive(frame);
    return true;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _AlertMesh extends StableMesh implements RelayCallAlerts {
  final alerts = <(String, String, String, String?)>[];
  @override
  bool get supportsRelayAlerts => true;
  @override
  Future<void> relayCallAlert(
    String peer,
    String id,
    String phase,
    String? title,
  ) async {
    alerts.add((peer, id, phase, title));
  }
}

class _Audio implements CallAudio {
  late void Function(List<Uint8List>) capture;
  final played = <int>[];
  @override
  Future<void> start(void Function(List<Uint8List>) callback) async =>
      capture = callback;
  void say(int value) => capture([
    Uint8List.fromList([value, 1, 2]),
  ]);
  @override
  void play(List<Uint8List> frames) => played.add(frames.first.first);
  @override
  void stop() {}
  @override
  Future<void> fallback() async {}
  @override
  void setMuted(bool muted) {}
  @override
  Map<String, Object?> stats() => {'mic': 1, 'out': 1, 'recv': played.length};
}

final _frame = Uint8List.fromList([
  1,
  ...img.encodeJpg(img.decodePng(fixturePng(320, 180))!, quality: 52),
]);

final _hdFrame = Uint8List.fromList([
  1,
  ...img.encodeJpg(img.decodePng(fixturePng(1280, 720))!, quality: 55),
]);

class _Camera implements FrameCamera {
  int starts = 0;
  int stops = 0;
  int? quality;
  @override
  Future<bool> permission() async => true;
  @override
  Future<void> start(bool front, {required bool hd}) async {
    starts++;
  }

  @override
  Future<Uint8List?> next(int level) async {
    quality = level;
    return level == 3 ? _hdFrame : _frame;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  late Bus bus;
  late User a, b;
  late _Audio voiceA, voiceB;
  late _Camera cameraA, cameraB;
  final cores = <Core>[];
  setUp(() {
    nodes.clear();
    cores.clear();
    bus = Bus();
    voiceA = _Audio();
    voiceB = _Audio();
    cameraA = _Camera();
    cameraB = _Camera();
  });
  tearDown(() async {
    for (final core in cores) {
      await core.close();
    }
  });

  Future<User> make(
    String name,
    _Audio voice,
    _Camera camera,
    RelayDial dial, {
    SimplexChat? client,
    RtcLink Function()? rtc,
  }) async {
    final mesh = _AlertMesh();
    final core = Core(
      mesh: mesh,
      raw: MemoryRawStore(),
      notifier: (_) {},
      timing: {
        ...timing,
        'netAck': 500,
        'switchDelay': 35,
        'callHold': 300,
        'callRing': 8000,
      },
      relayDial: dial,
      mobileFactory: client == null ? null : () async => client,
      rtcFactory: rtc,
      camera: camera,
      audio: CoreAudio(
        supported: () => true,
        create: () async => voice,
        ensureMic: () async {},
      ),
    );
    cores.add(core);
    await core.init();
    await core.createProfile(name);
    return User(mesh, core, core.state.profile!.ripploId, core.myInviteLink());
  }

  bool ready() =>
      a.core.internet.callReady(b.id) && b.core.internet.callReady(a.id);
  void network(User user, String kind, int generation) =>
      user.mesh.emit('networkRoute', {'kind': kind, 'generation': generation});

  Future<void> prepare({
    RelayDial? dial,
    bool enable = true,
    List<String> addresses = const ['one.example:8883'],
  }) async {
    a = await make('Mara', voiceA, cameraA, dial ?? bus.dial);
    b = await make('Ana', voiceB, cameraB, dial ?? bus.dial);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    a.mesh.offline = b.mesh.offline = true;
    network(a, 'mobile', 1);
    network(b, 'wifi', 1);
    await a.core.setInternetRelays(b.id, addresses);
    await b.core.setInternetRelays(a.id, addresses);
    if (enable) {
      await a.core.setInternetCalls(b.id, true);
      await b.core.setInternetCalls(a.id, true);
      await waitFor(ready, 5000);
    } else {
      await waitFor(
        () =>
            a.core.internet.status(b.id) == RelayStatus.online &&
            b.core.internet.status(a.id) == RelayStatus.online,
        5000,
      );
    }
  }

  Future<void> call() async {
    await a.core.startCall(b.id);
    await waitFor(() => b.state.call?.status == 'ringing', 3000);
    expect(b.state.call!.dir, 'in');
    await b.core.acceptCall();
    await waitFor(
      () =>
          a.state.call?.status == 'active' && b.state.call?.status == 'active',
      3000,
    );
  }

  group('SimpleX WebRTC', () {
    late _LoopRtc left, right;
    late Mailbox x, y;
    setUp(() async {
      left = _LoopRtc();
      right = _LoopRtc();
      left.other = right;
      right.other = left;
      x = Mailbox();
      y = Mailbox();
      x.other = y;
      y.other = x;
      a = await make(
        'Mara',
        voiceA,
        cameraA,
        bus.dial,
        client: x,
        rtc: () => left,
      );
      b = await make(
        'Ana',
        voiceB,
        cameraB,
        bus.dial,
        client: y,
        rtc: () => right,
      );
      network(a, 'wifi', 1);
      network(b, 'wifi', 1);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      connect(a.mesh, b.mesh);
      await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
      for (final u in ([a, b]..sort((x, y) => y.id.compareTo(x.id)))) {
        await u.core.mobile.enable(await u.core.mobile.policy());
      }
      await waitFor(
        () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
        18000,
      );
      for (final (u, other) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        network(u, 'mobile', 2);
        expect(u.core.rtc.available(other.id), false);
        await u.core.rtc.configure(other.id, const RtcOptions.direct());
      }
      await waitFor(
        () =>
            a.state.neighbors.isEmpty &&
            b.state.neighbors.isEmpty &&
            a.core.rtc.available(b.id) &&
            b.core.rtc.available(a.id),
      );
    });

    test('file negotiation after save consent over SimpleX without MQTT', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final bridge = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final commands = <MethodCall>[];
      final sent = Completer<bool>(), saved = Completer<bool>();
      bridge.setMockMethodCallHandler(documentChannel, (command) async {
        commands.add(command);
        if (command.method == 'sendStream') return sent.future;
        if (command.method == 'saveStream') return saved.future;
        return null;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
      Future<void> readyFile(String token) async {
        const codec = StandardMethodCodec();
        await bridge.handlePlatformMessage(documentChannel.name,
            codec.encodeMethodCall(MethodCall('streamReady',token)), (_) {});
      }
      final sender = a.core.documents, receiver = b.core.documents;
      expect(sender.preferInternet(b.id), isTrue);
      expect(sender.stage(b.id,'document.pdf',2000000001,'token'), isFalse);
      expect(sender.stage(b.id,'document.pdf',1048699,'token'), isTrue);
      final send = sender.start(sender.current!);
      await waitFor(() => commands.isNotEmpty);
      final src = commands.single;
      expect(src.method, 'sendStream');
      await readyFile(src.arguments['file']);
      await waitFor(() => receiver.current != null, 15000);
      expect(receiver.current!.name, 'document.pdf');
      expect(receiver.current!.internet, isTrue);
      expect(left.started || right.started, isFalse);
      final save = receiver.start(receiver.current!);
      await waitFor(() => commands.length == 2);
      final dst = commands.last;
      expect(dst.method, 'saveStream');
      expect(src.arguments['repair'], true);
      expect(dst.arguments['repair'], true);
      expect(dst.arguments['key'], src.arguments['key']);
      expect(dst.arguments['token'], isNull);
      await readyFile(src.arguments['file']);
      expect(left.started || right.started, isFalse);
      await readyFile(dst.arguments['file']);
      await waitFor(() => left.opened && right.opened, 24000);
      expect(a.state.call, isNull);
      expect(b.state.call, isNull);
      expect(bus.dials, 0);
      sent.complete(true);
      saved.complete(true);
      await Future.wait([send, save]);
      expect(sender.current!.outcome, 'status_delivered');
      expect(receiver.current!.outcome, 'documentSaved');
    });

    test('encrypted audio and video in both directions without MQTT', () async {
      network(b, 'wifi', 3);
      await waitFor(() => b.core.internet.path == InternetPath.wifi &&
          b.core.rtc.available(a.id), 15000);
      expect(a.core.internet.path, InternetPath.mobile);
      expect(a.core.callAccess(b.id)?.simplex, SimplexCallStatus.ready);
      expect(b.core.callAccess(a.id)?.simplex, SimplexCallStatus.ready);
      await call();
      expect(ready(), false);
      expect(bus.dials, 0);
      expect(a.state.call!['simplexCall'], isTrue);
      expect(b.state.call!['simplexCall'], isTrue);
      expect(cameraA.starts + cameraB.starts, 0);
      final controls = x.frames.length + y.frames.length;
      voiceA.say(7);
      voiceB.say(8);
      await waitFor(
        () => voiceA.played.contains(8) && voiceB.played.contains(7),
      );
      a.core.calls.video!.toggle();
      b.core.calls.video!.toggle();
      await waitFor(
        () =>
            a.core.calls.video!.remote.value != null &&
            b.core.calls.video!.remote.value != null,
      );
      expect(a.core.calls.video!.remote.value, _frame);
      expect(b.core.calls.video!.remote.value, _frame);
      expect(left.sent.any((packet) => packet.first == 4), true);
      expect(
        left.sent.where((packet) => packet.first == 4).first,
        isNot(_frame),
      );
      expect(x.frames.length + y.frames.length, controls);
      expect(a.state.outbox, isEmpty);
      expect(b.state.outbox, isEmpty);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
      expect(left.closed && right.closed, true);
    });
    test('adaptive WebRTC reaches 720p and 48 kbps both ways', () async {
      network(b, 'wifi', 3);
      await waitFor(() => b.core.internet.path == InternetPath.wifi &&
          b.core.rtc.available(a.id), 15000);
      await call();
      final timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        voiceA.say(7);
        voiceB.say(8);
      });
      try {
        a.core.calls.video!.toggle();
        b.core.calls.video!.toggle();
        await waitFor(() => cameraA.quality == 3 && cameraB.quality == 3 &&
            a.core.calls.video!.remote.value?.length == _hdFrame.length &&
            b.core.calls.video!.remote.value?.length == _hdFrame.length,
            16000);
        for (final u in [a, b]) {
          expect(u.state.call!['audioRate'], 48000);
          expect(u.state.call!['relayRttMs'], greaterThan(0));
          expect(u.core.calls.video!.economy, false);
          expect(u.core.calls.video!.receivedFps, greaterThan(0));
          expect(u.core.calls.video!.sentFps, greaterThan(0));
        }
        expect(voiceA.played, contains(8));
        expect(voiceB.played, contains(7));
        expect(bus.dials, 0);
        expect(a.core.calls.video!.remote.value, _hdFrame);
        expect(b.core.calls.video!.remote.value, _hdFrame);
        a.core.calls.video!.toggleEconomy();
        await waitFor(() => cameraA.quality == 1);
        expect(cameraA.starts, 1);
        expect(cameraB.quality, 3);
        timer.cancel();
        a.core.hangUp();
        await waitFor(() => b.state.call?.status == 'ended');
      } finally {
        timer.cancel();
      }
    });
    test('distinguish paired chat, consent, cellular validation and offline', () async {
      await a.core.rtc.configure(b.id, null);
      expect(a.core.mobile.paired(b.id), true);
      expect(a.core.callAccess(b.id)?.simplex, SimplexCallStatus.disabled);
      expect(a.core.callAccess(b.id)?.ready, false);
      await a.core.rtc.configure(b.id, const RtcOptions.direct());
      a.mesh.emit('networkRoute', {
        'kind': 'mobile', 'generation': 3, 'validated': false,
      });
      await waitFor(() => !a.core.internet.validated);
      expect(a.core.callAccess(b.id)?.simplex, SimplexCallStatus.validating);
      expect(a.core.callAccess(b.id)?.ready, false);
      network(a, 'mobile', 4);
      await waitFor(() => a.core.callAccess(b.id)?.ready == true);
      network(a, 'none', 5);
      await waitFor(() => a.core.internet.path == InternetPath.none);
      expect(a.core.callAccess(b.id), isNull);
      expect(a.state.call, isNull);
    });
    Future<void> bothRoutes() async {
      network(b, 'wifi', 3);
      await waitFor(() => b.core.internet.path == InternetPath.wifi &&
          b.core.rtc.available(a.id), 15000);
      for (final (u, peer) in [(a, b), (b, a)]) {
        await u.core.setInternetRelays(peer.id, ['one.example:8883']);
        await u.core.setInternetCalls(peer.id, true);
      }
      await waitFor(ready, 5000);
    }

    int alerts() => (b.mesh as _AlertMesh).alerts
        .where((entry) => entry.$3 == 'ringing').length;

    void newLinks() {
      left = _LoopRtc();
      right = _LoopRtc();
      left.other = right;
      right.other = left;
    }

    Future<void> speak(int n) async {
      voiceA.say(n);
      voiceB.say(n + 1);
      await waitFor(() => voiceA.played.contains(n + 1) &&
          voiceB.played.contains(n), 5000);
    }

    Future<void> localStart({bool outgoing = true, bool incoming = true,
        bool turn = false}) async {
      for (final (u, other, enabled) in [(a, b, outgoing), (b, a, incoming)]) {
        network(u, 'wifi', 3);
        u.mesh.offline = false;
        // The direct call uses the original setup, without touching the switch.
        if (turn || !enabled) {
          await u.core.rtc.configure(other.id, turn
              ? RtcOptions.turn('turn.example:5349', 'user', 'test')
              : const RtcOptions.direct(wifiHandover: false));
        }
        final row = await u.core.db.get('kv', 'rtcCalls/${u.id}/${other.id}');
        expect((row as Map)['wifiHandover'], enabled);
        expect(u.core.rtc.options(other.id)?.wifiHandover, enabled);
      }
      connect(a.mesh, b.mesh);
      await waitFor(() => a.core.neighborOf(b.id, null) != null &&
          b.core.neighborOf(a.id, null) != null &&
          a.core.rtc.available(b.id) && b.core.rtc.available(a.id), 15000);
      await call();
      expect(a.state.call!['internetPath'], isNull);
      expect(left.started || right.started, false);
      await speak(60);
    }

    void loseWifi(User u, User other) {
      u.mesh.offline = true;
      u.mesh.neighbors.clear();
      u.core.onNeighbor({
        'node': other.mesh.node, 'medium': 'lan', 'up': false, 'kbps': 0,
      });
    }

    test('local Wi-Fi moves to SimpleX without ringing again', () async {
      await localStart();
      final id = a.state.call!.id;
      final since = a.state.call!.startedAt;
      expect(a.state.call!['wifiHandover'], true);
      a.core.calls.video!.toggle();
      await waitFor(() => cameraA.starts == 1);
      network(a, 'mobile', 4);
      loseWifi(a, b);
      loseWifi(b, a);
      await waitFor(() => left.started && right.started &&
          a.core.rtc.connected && b.core.rtc.connected, 20000);
      await speak(62);
      b.core.calls.video!.toggle();
      await waitFor(() => a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null &&
          left.sent.any((p) => p.first == 4) &&
          right.sent.any((p) => p.first == 4), 5000);
      expect(a.state.call!.id, id);
      expect(b.state.call!.id, id);
      expect(a.state.call!.startedAt, since);
      expect(a.state.call!['simplexCall'], true);
      expect(a.state.call!['internetPath'], 'mobile');
      expect(b.state.call!['repairRtc'], false);
      expect(cameraA.starts, 1);
      expect(alerts(), 0);
      expect(bus.dials, 0);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
    });

    test('local Wi-Fi stale on both phones after a mobile switch', () async {
      await localStart();
      a.mesh.neighbors.clear();
      b.mesh.neighbors.clear();
      network(a, 'mobile', 4);
      await waitFor(() => a.core.rtc.connected && b.core.rtc.connected, 15000);
      await speak(34);
      expect(alerts(), 0);
    });

    test('local Wi-Fi brief interruption keeps the local call', () async {
      await localStart();
      final id = a.state.call!.id;
      loseWifi(a, b);
      loseWifi(b, a);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      a.mesh.offline = b.mesh.offline = false;
      connect(a.mesh, b.mesh);
      await waitFor(() => a.core.neighborOf(b.id, null) != null &&
          b.core.neighborOf(a.id, null) != null);
      await speak(36);
      expect(a.state.call!.id, id);
      expect(a.state.call!['repairRtc'], isNot(true));
      expect(left.started || right.started, false);
    });

    test('local Wi-Fi hangup before negotiation ends both calls', () async {
      await localStart();
      loseWifi(a, b);
      loseWifi(b, a);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended', 3000);
      expect(left.started || right.started, false);
    });

    test('local Wi-Fi requires both consents before the invitation', () async {
      await localStart(incoming: false);
      await b.core.rtc.configure(a.id, const RtcOptions.direct(wifiHandover: true));
      expect(a.core.calls.wifiRole(b.id, a.state.call!.id!), isNull);
      expect(b.core.calls.wifiRole(a.id, b.state.call!.id!), isNull);
      network(a, 'mobile', 4);
      loseWifi(a, b);
      loseWifi(b, a);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(left.started || right.started, false);
    });

    test('local Wi-Fi respects caller opt-out', () async {
      await localStart(outgoing: false);
      expect(b.core.calls.wifiRole(a.id, b.state.call!.id!), isNull);
      expect(a.core.calls.wifiRole(b.id, a.state.call!.id!), isNull);
    });

    test('local Wi-Fi caller recovers after offline gap using TURN only', () async {
      await localStart(turn: true);
      a.core.setMuted(true);
      network(a, 'none', 4);
      loseWifi(a, b);
      b.mesh.neighbors.clear(); // The recipient still sees a stale LAN route.
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(left.started || right.started, false);
      network(a, 'mobile', 5);
      await waitFor(() => a.core.rtc.connected && b.core.rtc.connected, 20000);
      expect(left.options?.relayOnly, true);
      expect(right.options?.relayOnly, true);
      expect(a.state.call!.muted, true);
      a.core.setMuted(false);
      await speak(70);
    });

    test('local Wi-Fi revocation prevents a new link', () async {
      await localStart();
      await a.core.rtc.configure(b.id, const RtcOptions.direct(wifiHandover: false));
      expect(a.core.calls.wifiRole(b.id, a.state.call!.id!), isNull);
      await speak(84);
      loseWifi(b, a);
      loseWifi(a, b);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(left.started, false);
      expect(a.core.rtc.connected, false);
    });

    test('live handover restores encrypted audio and video in the same call', () async {
      network(b, 'wifi', 3);
      await waitFor(() => b.core.internet.path == InternetPath.wifi &&
          b.core.rtc.available(a.id), 15000);
      await call();
      await speak(20);
      final id = a.state.call!.id;
      final since = a.state.call!.startedAt;
      final previous = left, other = right;
      a.core.calls.video!.toggle();
      b.core.calls.video!.toggle();
      await waitFor(() => a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null);
      newLinks();
      network(b, 'mobile', 4);
      other.connection(false);
      expect(b.state.call!['repairRtc'], true);
      await waitFor(() => left.started && right.started &&
          a.core.rtc.connected && b.core.rtc.connected, 20000);
      expect(previous.closed && other.closed, true);
      // A stale event from either retired channel must not close the new one.
      previous.connection(false);
      other.connection(false);
      expect(a.core.rtc.connected && b.core.rtc.connected, true);
      await speak(30);
      await waitFor(() => a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null &&
          left.sent.any((p) => p.first == 4) &&
          right.sent.any((p) => p.first == 4), 5000);
      expect(a.state.call!.id, id);
      expect(b.state.call!.id, id);
      expect(a.state.call!.startedAt, since);
      expect(a.state.call!['reconnecting'], false);
      expect(b.state.call!['repairRtc'], false);
      expect(cameraA.starts, 1);
      expect(cameraB.starts, 1);
      expect(alerts(), 1);
      expect(bus.dials, 0);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
    });

    test('both links can fail together without changing TURN or mute', () async {
      final cfg = RtcOptions.turn('turn.example:5349', 'user', 'test');
      await a.core.rtc.configure(b.id, cfg);
      await b.core.rtc.configure(a.id, cfg);
      await call();
      await speak(10);
      final id = a.state.call!.id;
      a.core.setMuted(true);
      final oldA = left, oldB = right;
      newLinks();
      network(a, 'wifi', 3);
      network(b, 'wifi', 3);
      oldA.connection(false);
      oldB.connection(false);
      await waitFor(() => left.started && right.started &&
          a.core.rtc.connected && b.core.rtc.connected, 6000);
      expect(left.options, same(cfg));
      expect(right.options, same(cfg));
      expect(a.state.call!.muted, true);
      expect(a.state.call!.id, id);
      expect(alerts(), 1);
      expect(a.state.call!['repairRtc'], true);
      voiceB.say(40);
      await waitFor(() => voiceA.played.contains(40));
      expect(a.state.call!['repairRtc'], false);
    });

    test('caller requests repair after offline interval and camera stays off', () async {
      await call();
      await speak(10);
      a.core.calls.video!.toggle();
      await waitFor(() => a.state.call!['cameraOn'] == true);
      final oldA = left;
      newLinks();
      network(a, 'none', 3);
      await waitFor(() => a.core.internet.path == InternetPath.none);
      oldA.connection(false);
      a.core.calls.video!.toggle();
      await pause(1200);
      expect(left.started || right.started, false);
      network(a, 'wifi', 4);
      await waitFor(() => left.started && right.started &&
          a.core.rtc.connected && b.core.rtc.connected, 6000);
      await speak(33);
      expect(a.state.call!['cameraOn'], false);
      expect(cameraA.starts, 1);
      expect(cameraA.stops, 1);
      expect(alerts(), 1);
    });

    test('a healthy path change keeps the working channel', () async {
      await call();
      final oldA = left;
      newLinks();
      network(a, 'wifi', 3);
      for (int n = 0; n < 7; n++) {
        await speak(50 + n);
        await pause(500);
      }
      expect(left.started || right.started, false);
      expect(oldA.closed, false);
      expect(a.state.call?.status, 'active');
    });

    test('silent channel after switching networks triggers one repair', () async {
      await call();
      await speak(70);
      newLinks();
      network(a, 'wifi', 3);
      await waitFor(() => left.started && right.started &&
          a.core.rtc.connected && b.core.rtc.connected, 7500);
      await speak(72);
      expect(alerts(), 1);
      expect(a.state.call?['repairRtc'], false);
    });

    test('hangup during repair cancels late responses and does not ring', () async {
      await call();
      final old = left;
      newLinks();
      old.connection(false);
      y.slow = true;
      await waitFor(() => right.started);
      a.core.hangUp();
      await waitFor(() => b.state.call == null && a.state.call == null);
      await pause(1500);
      expect(left.started, false);
      expect(right.closed, true);
      expect(alerts(), 1);
      expect(a.core.rtc.owns(b.id) || b.core.rtc.owns(a.id), false);
    });

    test('a legacy peer retains the original link failure behavior', () async {
      b.mesh.sealHook = (tag, bytes) {
        final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
        msg.remove('resume');
        return b.mesh.sig.signalSeal(tag, Uint8List.fromList(
            convert.utf8.encode(convert.jsonEncode(msg))));
      };
      await call();
      left.connection(false);
      expect(a.state.call?.reason, 'lost');
      expect(a.core.rtc.owns(b.id), false);
      expect(alerts(), 1);
    });

    void breakWebRtc() {
      final oldA = left, oldB = right;
      newLinks();
      right.reject = true;
      oldA.connection(false);
      oldB.connection(false);
    }

    test('MQTT recovery carries audio and video in the same call', () async {
      await bothRoutes();
      await call();
      await speak(32);
      final id = a.state.call!.id;
      final since = a.state.call!.startedAt;
      a.core.calls.video!.toggle();
      b.core.calls.video!.toggle();
      await waitFor(() => a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null);
      final oldA = left, oldB = right;
      a.core.setMuted(true);
      breakWebRtc();
      await waitFor(() => a.state.call?['mqttResumed'] == true &&
          b.state.call?['mqttResumed'] == true, 15000);
      expect(oldA.closed && oldB.closed, true);
      expect(a.state.call!.muted, true);
      expect(a.state.call!['simplexCall'], false);
      expect(b.state.call!['mqttCall'], true);
      expect(a.core.rtc.owns(b.id) || b.core.rtc.owns(a.id), false);
      expect(a.state.call!.id, id);
      expect(b.state.call!.id, id);
      expect(a.state.call!.startedAt, since);
      expect(a.core.calls.video!.remote.value, isNull);
      expect(b.core.calls.video!.remote.value, isNull);
      a.core.setMuted(false);
      await speak(41);
      await waitFor(() => a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null, 6000);
      expect(cameraA.starts, 1);
      expect(cameraB.starts, 1);
      expect(a.state.call!['repairRtc'], false);
      expect(b.state.call!['repairRtc'], false);
      expect(alerts(), 1);
      expect(a.state.outbox, isEmpty);
      expect(b.state.outbox, isEmpty);
      oldA.connection(false);
      expect(a.state.call!['mqttResumed'], true);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
    });

    test('MQTT recovery keeps TURN-only calls on WebRTC', () async {
      await bothRoutes();
      await b.core.rtc.configure(a.id,
          RtcOptions.turn('turn.example:5349', 'user', 'test'));
      await call();
      await speak(20);
      breakWebRtc();
      await Future<void>.delayed(const Duration(seconds: 7));
      expect(a.state.call!['simplexCall'], true);
      expect(b.state.call!['simplexCall'], true);
      expect(right.options?.relayOnly, true);
      expect(alerts(), 1);
    });

    test('MQTT recovery requires negotiation with the peer', () async {
      await bothRoutes();
      b.mesh.sealHook = (tag, bytes) {
        final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
        msg.remove('mqttResume');
        return b.mesh.sig.signalSeal(tag, Uint8List.fromList(
            convert.utf8.encode(convert.jsonEncode(msg))));
      };
      await call();
      await speak(20);
      breakWebRtc();
      await Future<void>.delayed(const Duration(seconds: 7));
      expect(a.state.call!['simplexCall'], true);
      expect(b.state.call!['simplexCall'], true);
      expect(alerts(), 1);
    });

    Future<void> loseTransferReceipt() async {
      await bothRoutes();
      await call();
      await speak(20);
      bus.loseReceipt = true;
      // Only the caller can send the transfer request in this scenario.
      b.mesh.sealHook = (tag, bytes) {
        final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
        if (msg['k'] == 'switchMqtt') throw StateError('offline');
        return b.mesh.sig.signalSeal(tag, bytes);
      };
      breakWebRtc();
      await waitFor(() => b.state.call?['mqttResumed'] == true, 12000);
      expect(a.state.call!['simplexCall'], true);
    }

    test('MQTT recovery can end before a lost receipt with SMP down', () async {
      await loseTransferReceipt();
      x.reject = true;
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended', 2000);
      expect(alerts(), 1);
    });

    test('MQTT recovery accepts valid audio after a lost receipt', () async {
      await loseTransferReceipt();
      voiceB.say(71);
      await waitFor(() => a.state.call?['mqttResumed'] == true &&
          voiceA.played.contains(71), 2000);
      bus.loseReceipt = false;
      await speak(72);
      expect(alerts(), 1);
    });

    test('MQTT recovery respects withdrawal during an active call', () async {
      await bothRoutes();
      await call();
      await speak(20);
      await a.core.setInternetCalls(b.id, false);
      breakWebRtc();
      await Future<void>.delayed(const Duration(seconds: 7));
      expect(a.core.internet.callReady(b.id), false);
      expect(a.state.call!['simplexCall'], true);
      expect(b.state.call!['simplexCall'], true);
    });

    test('MQTT recovery keeps WebRTC when it recovers first', () async {
      await bothRoutes();
      await call();
      await speak(20);
      final previous = left, other = right;
      newLinks();
      previous.connection(false);
      other.connection(false);
      await waitFor(() => a.core.rtc.connected && b.core.rtc.connected, 4000);
      await speak(30);
      expect(a.state.call!['simplexCall'], true);
      expect(b.state.call!['simplexCall'], true);
      expect(alerts(), 1);
    });

    test('dual routes prefer a confirmed SimpleX peer and ring once', () async {
      await bothRoutes();
      await call();
      expect(a.state.call!['simplexCall'], isTrue);
      expect(b.state.call!['simplexCall'], isTrue);
      expect(a.state.call!['checkingRoute'], false);
      expect(a.state.call!['mqttCall'], isNull);
      expect(alerts(), 1);
      voiceA.say(7);
      voiceB.say(8);
      await waitFor(() =>
          voiceA.played.contains(8) && voiceB.played.contains(7));
      a.core.calls.video!.toggle();
      b.core.calls.video!.toggle();
      await waitFor(() =>
          a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null);
      expect(a.state.outbox, isEmpty);
      expect(b.state.outbox, isEmpty);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
    });

    test('dual routes call an MQTT-only peer without starting ICE', () async {
      await bothRoutes();
      await b.core.rtc.configure(a.id, null);
      await a.core.startCall(b.id);
      await waitFor(() => a.state.call?['checkingRoute'] == true);
      expect(b.state.call, isNull);
      await waitFor(() => b.state.call?.status == 'ringing', 6000);
      expect(a.state.call!['mqttCall'], true);
      expect(a.core.rtc.owns(b.id), false);
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.status == 'active');
      voiceA.say(7);
      voiceB.say(8);
      await waitFor(() =>
          voiceA.played.contains(8) && voiceB.played.contains(7));
      a.core.calls.video!.toggle();
      b.core.calls.video!.toggle();
      await waitFor(() =>
          a.core.calls.video!.remote.value != null &&
          b.core.calls.video!.remote.value != null);
      expect(left.started || right.started, false);
      expect(alerts(), 1);
      expect(a.state.outbox, isEmpty);
      expect(b.state.outbox, isEmpty);
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
    });

    test('late SimpleX response cannot replace a ringing MQTT offer', () async {
      await bothRoutes();
      final previous = x.frames.length;
      a.core.timing['callProbe'] = 600;
      y.slow = true;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing', 6000);
      expect(a.state.call!['mqttCall'], true);
      final id = b.state.call!.id;
      await waitFor(() => x.frames.length > previous, 3000);
      await a.core.mobile.sync();
      expect(a.state.call!['mqttCall'], true);
      expect(a.state.call!['simplexCall'], isNull);
      expect(b.state.call!.id, id);
      b.core.hangUp();
      await waitFor(() => a.state.call?.reason == 'declined');
      expect(id, a.state.call!.id);
      expect(alerts(), 1);
      expect(left.started || right.started, false);
    });

    test('failed SMP upload switches to MQTT without waiting for ringing timeout', () async {
      await bothRoutes();
      x.reject = true;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing', 2000);
      expect(a.state.call!['mqttCall'], true);
      expect(alerts(), 1);
      expect(left.started || right.started, false);
      b.core.hangUp();
      await waitFor(() => a.state.call?.reason == 'declined');
    });

    test('cancelling while checking never sends an invitation', () async {
      await bothRoutes();
      x.slow = true;
      await a.core.startCall(b.id);
      await waitFor(() => a.state.call?['checkingRoute'] == true);
      a.core.hangUp();
      await waitFor(() => x.submissions.isNotEmpty, 3000);
      await Future<void>.delayed(const Duration(milliseconds: 2750));
      expect(a.state.call, isNull);
      expect(b.state.call, isNull);
      expect(alerts(), 0);
      expect(left.started || right.started, false);
    });

    test('failed WebRTC is retried only by a new explicit MQTT call', () async {
      await bothRoutes();
      right.reject = true;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing', 5000);
      final id = b.state.call!.id;
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.reason == 'lost');
      await waitFor(() => a.state.call == null && b.state.call == null);
      expect(alerts(), 1);
      await a.core.startMqttCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      expect(b.state.call!.id, isNot(id));
      expect(a.state.call!['mqttCall'], true);
      expect(a.state.call!['simplexCall'], isNull);
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.status == 'active');
      voiceB.say(9);
      await waitFor(() => voiceA.played.contains(9));
      expect(alerts(), 2);
    });

    test('MQTT retry never falls back to SimpleX without mutual consent', () async {
      expect(a.core.rtc.available(b.id), true);
      expect(await codeOf(a.core.startMqttCall(b.id)), 'call_no_link');
      expect(a.state.call, isNull);
      expect(b.state.call, isNull);
      expect(alerts(), 0);
    });

    test('decline never starts ICE, mic capture or video', () async {
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      b.core.hangUp();
      await waitFor(() => a.state.call?.reason == 'declined');
      expect(left.started || right.started, false);
      expect(cameraA.starts + cameraB.starts, 0);
      expect(a.core.rtc.owns(b.id), false);
    });
    test('radio-only ends a call and closes the data channel', () async {
      await call();
      a.mesh.emit('radioOnly', {'enabled': true});
      await waitFor(() => left.closed);
      expect(a.state.call?.status, 'ended');
      expect(a.core.rtc.available(b.id), false);
    });
    test('a failed WebRTC negotiation stops both peers', () async {
      right.reject = true;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      await b.core.acceptCall();
      await waitFor(
        () =>
            a.state.call?.status == 'ended' && b.state.call?.status == 'ended',
      );
      expect(left.started, false);
      expect(right.closed, true);
    });
    test('no inbound call when the peer has opted out', () async {
      await b.core.rtc.configure(a.id, null);
      await a.core.startCall(b.id);
      await waitFor(() => y.frames.isNotEmpty);
      await b.core.mobile.sync();
      expect(b.state.call, isNull);
      expect(left.started || right.started, false);
      a.core.hangUp();
    });
  });

  Future<void> verifyHd() async {
    await call();
    final timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      voiceA.say(7);
      voiceB.say(8);
    });
    try {
      final video = a.core.calls.video!;
      expect(video.economy, isFalse);
      video.toggle();
      await waitFor(() => cameraA.quality == 2, 3000);
      expect(a.core.internet.hdReady(b.id), isFalse);
      await waitFor(
        () =>
            cameraA.quality == 3 &&
            b.core.calls.video?.remote.value?.length == _hdFrame.length,
        16000,
      );
      expect(b.core.calls.video!.remote.value, _hdFrame);
      expect(a.state.call!['audioRate'], 48000);
      expect(cameraA.starts, 1);
      expect(cameraB.starts, 0);
      expect(voiceB.played, contains(7));
      expect(voiceA.played, contains(8));
      video.stop();
      await waitFor(() => !a.core.internet.hdReady(b.id), 2000);
      timer.cancel();
      a.core.hangUp();
    } finally {
      timer.cancel();
    }
  }

  test('video samples allow HD and camera off clears the promotion', () async {
    await prepare();
    await verifyHd();
  });

  Future<void> exchange() async {
    await call();
    expect(a.state.call!['internetPath'], 'mobile');
    expect(b.state.call!['internetPath'], 'internet');
    expect(cameraA.starts + cameraB.starts, 0);
    voiceA.say(7);
    voiceB.say(8);
    await waitFor(
      () => voiceA.played.contains(8) && voiceB.played.contains(7),
      3000,
    );
    a.core.calls.video!.toggle();
    await waitFor(() => b.core.calls.video!.remote.value != null, 3000);
    expect(b.core.calls.video!.remote.value, _frame);
    expect(cameraA.quality, 2);
    expect(cameraB.starts, 0);
    b.core.calls.video!.toggle();
    await waitFor(() => a.core.calls.video!.remote.value != null, 3000);
    expect(a.core.calls.video!.remote.value, _frame);
    a.core.calls.video!.toggleEconomy();
    await waitFor(() => cameraA.quality == 1, 3000);
    final id = b.state.call!.id;
    network(b, 'mobile', 2);
    await waitFor(
      () => b.core.internet.path == InternetPath.mobile && ready(),
      5000,
    );
    voiceB.say(9);
    voiceA.say(10);
    await waitFor(
      () => voiceA.played.contains(9) && voiceB.played.contains(10),
      3000,
    );
    expect(b.state.call!.id, id);
    expect(a.core.calls.video!.economy, true);
    expect(a.state.outbox, isEmpty);
    expect(b.state.outbox, isEmpty);
    a.core.hangUp();
    await waitFor(() => b.state.call?.status == 'ended', 2000);
    expect(b.state.call?.reason, 'ended');
    expect(cameraA.stops, 1);
    expect(cameraB.stops, 1);
  }

  test('HD requires three fresh video replies after a lost probe', () async {
    await prepare();
    final routes = a.core.internet;
    final original = js.now;
    var time = original() + 15000;
    js.now = () => time;
    addTearDown(() => js.now = original);
    final frame = Uint8List(64)
      ..[0] = 4
      ..[1] = 1;

    Future<void> sample({bool lose = false}) async {
      time += 2100;
      bus.packets.clear();
      bus.tamper = lose;
      expect(await routes.sendMedia(b.id, frame), isTrue);
      await waitFor(() => bus.packets.length >= (lose ? 2 : 3), 1000);
      await pause(40);
      bus.tamper = false;
    }

    await sample();
    await sample();
    expect(routes.hdReady(b.id), isFalse);
    await sample(lose: true);
    await sample();
    await sample();
    expect(routes.hdReady(b.id), isFalse);
    await sample();
    expect(routes.hdReady(b.id), isTrue);
    expect(routes.fastVideo(b.id), isFalse);
    await sample();
    await sample();
    expect(routes.fastVideo(b.id), isTrue);
    time += 5000;
    expect(routes.fastVideo(b.id), isFalse);
    expect(routes.hdReady(b.id), isFalse);
    await sample();
    expect(routes.hdReady(b.id), isFalse);
  });

  test(
    'RTT samples expire, return with media and reset on network change',
    () async {
      await prepare();
      await call();
      final routes = a.core.internet;
      expect(routes.callRttMs(b.id), greaterThan(0));
      final original = js.now;
      var time = original() + 15000;
      js.now = () => time;
      addTearDown(() => js.now = original);
      expect(routes.callRttMs(b.id), 0);
      bus.packets.clear();
      voiceA.say(6);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(routes.callRttMs(b.id), 1);
      expect(voiceB.played, contains(6));
      expect(bus.packets, hasLength(3));
      time += 500;
      voiceA.say(8);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bus.packets, hasLength(4));
      network(a, 'none', 2);
      await waitFor(() => routes.path == InternetPath.none);
      expect(routes.callRttMs(b.id), 0);
    },
  );

  test('configured text relays need both call permissions', () async {
    await prepare(enable: false);
    expect(a.core.callAccess(b.id)?.mqtt, MqttCallStatus.disabled);
    expect(await codeOf(a.core.startCall(b.id)), 'call_no_link');
    await a.core.setInternetCalls(b.id, true);
    await waitFor(
      () => a.core.internet.status(b.id) == RelayStatus.online,
      3000,
    );
    expect(ready(), false);
    expect(a.core.callAccess(b.id)?.mqtt, MqttCallStatus.waiting);
    expect(await codeOf(a.core.startCall(b.id)), 'call_no_link');
    await b.core.setInternetCalls(a.id, true);
    await waitFor(ready, 3000);
    expect(a.core.callAccess(b.id)?.mqtt, MqttCallStatus.ready);
    expect((await a.core.db.get('relays', b.id) as Map)['calls'], true);
    await a.core.setInternetCalls(b.id, false);
    await waitFor(
      () => a.core.internet.status(b.id) == RelayStatus.online,
      3000,
    );
    expect(ready(), false);
    expect(await a.core.db.get('relays', b.id), ['one.example:8883']);
    final text = await a.core.sendText(b.id, 'Text only');
    await waitFor(() => text.status == 'delivered', 3000);
  });

  test(
    'two-way media and hangup survive a network generation change',
    () async {
      await prepare();
      await exchange();
    },
  );

  test(
    'forged, replayed and previous session frames cannot restart playback',
    () async {
      await prepare();
      await call();
      await pause(40);
      bus.packets.clear();
      bus.duplicate = true;
      voiceA.say(21);
      await waitFor(() => voiceB.played.isNotEmpty, 2000);
      final old = bus.packets.first;
      bus.duplicate = false;
      bus.tamper = true;
      voiceA.say(22);
      await pause(60);
      bus.tamper = false;
      expect(voiceB.played, [21]);
      network(b, 'none', 2);
      await waitFor(
        () => b.core.internet.status(a.id) == RelayStatus.offline,
        1000,
      );
      network(b, 'mobile', 3);
      await waitFor(ready, 4000);
      bus.clients
          .firstWhere((w) => w.topics.contains(old.topic))
          .input(old.topic, old.body);
      voiceA.say(23);
      await waitFor(() => voiceB.played.contains(23), 2000);
      expect(voiceB.played, [21, 23]);
      b.core.internet.restrictToRadio(true);
      voiceA.say(24);
      await pause(80);
      expect(voiceB.played, [21, 23]);
      expect(b.core.internet.callReady(a.id), false);
    },
  );

  test(
    'direct call continues over relay after losing the local neighbor',
    () async {
      await prepare();
      a.mesh.offline = b.mesh.offline = false;
      connect(a.mesh, b.mesh);
      await waitFor(
        () =>
            a.core.neighborOf(b.id, null) != null &&
            b.core.neighborOf(a.id, null) != null,
        3000,
      );
      await call();
      expect(a.state.call!['internetPath'], isNull);
      final callId = a.state.call!.id;
      voiceA.say(42);
      await waitFor(() => voiceB.played.contains(42), 2000);
      a.mesh.offline = b.mesh.offline = true;
      for (final pair in [(a, b), (b, a)]) {
        pair.$1.mesh.neighbors.clear();
        pair.$1.core.onNeighbor({
          'node': pair.$2.mesh.node,
          'medium': 'lan',
          'up': false,
          'kbps': 0,
        });
      }
      voiceB.say(44);
      voiceA.say(45);
      await waitFor(
        () => voiceA.played.contains(44) && voiceB.played.contains(45),
        2500,
      );
      await waitFor(() => a.state.call?['internetPath'] == 'mobile', 2000);
      expect(a.state.call!.id, callId);
      expect(a.core.calls.video!.economy, false);
    },
  );

  test(
    'backup relay carries media when the primary silently drops the offer',
    () async {
      await prepare(addresses: ['one.example:8883', 'two.example:8883']);
      await pause(80);
      bus.drop.add('one.example:8883');
      await call();
      bus.packets.clear();
      voiceA.say(33);
      voiceB.say(34);
      await waitFor(
        () => voiceA.played.contains(34) && voiceB.played.contains(33),
        2000,
      );
      expect(bus.packets.map((packet) => packet.address).toSet(), {
        'two.example:8883',
      });
    },
  );

  test(
    'enabled Internet video takes precedence over Bluetooth and stops in radio-only mode',
    () async {
      await prepare();
      for (final pair in [(a, b), (b, a)]) {
        pair.$1.core.onNeighbor({
          'node': pair.$1.core.nodeOf(pair.$2.id),
          'medium': 'l2cap',
          'up': true,
          'kbps': 300,
        });
      }
      await call();
      expect(a.state.call!['internetPath'], 'mobile');
      a.core.calls.video!.toggle();
      await waitFor(() => b.core.calls.video!.remote.value != null, 2000);
      a.core.internet.restrictToRadio(true);
      await waitFor(() => cameraA.stops == 1, 2000);
      expect(a.core.internet.callReady(b.id), false);
    },
  );

  test(
    'saving unchanged addresses preserves consent but replacing them clears it',
    () async {
      await prepare();
      await a.core.setInternetRelays(b.id, ['ONE.example']);
      expect(a.core.internet.callsEnabled(b.id), true);
      await a.core.setInternetRelays(b.id, ['different.example']);
      expect(a.core.internet.callsEnabled(b.id), false);
      expect(await a.core.db.get('relays', b.id), ['different.example:8883']);
    },
  );

  test('only the matching Android decline ends a ringing offer', () async {
    await prepare();
    await a.core.startCall(b.id);
    await waitFor(() => b.state.call?.status == 'ringing', 3000);
    final id = b.state.call!.id!;
    final alerts = (b.mesh as _AlertMesh).alerts;
    expect(alerts, [(a.id, id, 'ringing', 'Mara')]);
    expect((a.mesh as _AlertMesh).alerts, isEmpty);
    b.mesh.emit('relayDecline', {'peer': b.id, 'id': id});
    b.mesh.emit('relayDecline', {'peer': a.id, 'id': 'stale'});
    expect(b.state.call?.status, 'ringing');
    b.mesh.emit('relayDecline', {'peer': a.id, 'id': id});
    await waitFor(() => a.state.call?.reason == 'declined', 2000);
    expect(alerts.last, (a.id, id, 'closed', null));
    expect(cameraA.starts + cameraB.starts, 0);
    expect(b.state.call?.reason, 'declined');
  });

  test(
    'app lock hides caller and remote cancellation clears once as missed',
    () async {
      await prepare();
      b.state.settings.appLock = true;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing', 3000);
      final id = b.state.call!.id!;
      a.core.hangUp();
      await waitFor(() => b.state.call?.reason == 'missed', 2000);
      expect((b.mesh as _AlertMesh).alerts, [
        (a.id, id, 'ringing', null),
        (a.id, id, 'missed', null),
      ]);
    },
  );

  test(
    'accept clears notification before audio and ignores a late decline',
    () async {
      await prepare();
      await call();
      final id = b.state.call!.id!;
      expect((b.mesh as _AlertMesh).alerts.last, (a.id, id, 'answered', null));
      b.mesh.emit('relayDecline', {'peer': a.id, 'id': id});
      expect(b.state.call?.status, 'active');
      expect(cameraB.starts, 0);
      b.core.hangUp();
      expect((b.mesh as _AlertMesh).alerts, hasLength(2));
    },
  );

  test('a declined internet call never starts media', () async {
    await prepare();
    await a.core.startCall(b.id);
    await waitFor(() => b.state.call?.status == 'ringing', 3000);
    b.core.hangUp();
    await waitFor(() => a.state.call?.reason == 'declined', 1500);
    expect(cameraA.starts + cameraB.starts, 0);
  });

  final ca = Platform.environment['MESSENGER_TEST_CA'];
  if (ca != null) {
    test(
      'local Mosquitto TLS carries an HD frame with two-way audio',
      () async {
        final context = SecurityContext(withTrustedRoots: false)
          ..setTrustedCertificates(ca);
        await prepare(
          dial: (addr, topics, input, down) =>
              MqttRelay.connect(addr, topics, input, down, context: context),
          addresses: ['127.0.0.1:18660'],
        );
        await verifyHd();
      },
    );
    test(
      'real local Mosquitto TLS carries both media streams and reconnects',
      () async {
        final context = SecurityContext(withTrustedRoots: false)
          ..setTrustedCertificates(ca);
        await prepare(
          dial: (addr, topics, input, down) =>
              MqttRelay.connect(addr, topics, input, down, context: context),
          addresses: ['127.0.0.1:18660'],
        );
        await exchange();
      },
    );
  }
}
