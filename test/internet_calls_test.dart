import 'package:ripplo/crypto/contact_card_codec.dart' show RipploError;
import 'support/audio_proxy.dart';
import 'support/relay_fixture.dart';
import 'support/retired/mqtt_relay.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert' as convert;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:ripplo/core/app_state.dart' show Msg, SecurityProfile;
import 'package:ripplo/simplex/tor.dart' show TorGateway;
import 'package:ripplo/simplex/overlay_call_negotiation.dart';
import 'package:ripplo/simplex/overlay_media_link.dart';
import 'package:ripplo/simplex/transport_policy.dart';
import 'overlay_call_media_test.dart' show PeerWire;
import 'automatic_routes_test.dart' show torCallHarness;
import 'package:ripplo/core/direct_document.dart';
import 'package:image/image.dart' as img;
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show RelayCallAlerts;

import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show StableMesh;
import 'support/fixtures.dart' show fixturePng;

import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/simplex/chat.dart';
import 'simplex_test.dart' show MailboxGateway, Mailbox, DualMailbox, LocalEngine;
import 'support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart' show random, hex;

// In-memory *native-provider contract* fixture. The app still performs actual
// authenticated SMP signaling, call owner, inner AEAD, outer proof, media
// frame transport, playback, camera and the separate working Tor reserve.
class _OverlayFixture {
  final leases = <String, _OverlayReservation>{};
  final allocations = <int>[0, 0];
  _OverlayProvider provider(int side) => _OverlayProvider(this, side);
  void blackhole() {
    for (final lease in leases.values) { lease.wire.blackhole = true; }
  }
}

class _OverlayProvider implements PendingCallProvider {
  @override
  void cancelPending(String callId, String peer, String generation) {}
  _OverlayProvider(this.fixture, this.side);
  final _OverlayFixture fixture;
  final int side;
  @override bool ready(PrivateTransport transport) =>
      transport == PrivateTransport.lokinet || transport == PrivateTransport.veilid;
  @override Future<OverlayCallReservation?> reserve(PrivateTransport route, {
    required String callId, required String peer, required String generation,
  }) async {
    fixture.allocations[side]++;
    final endpoint = OverlayCallEndpoint.parse(route == PrivateTransport.lokinet
        ? {'route':route.name, 'endpoint':'${side == 0 ? 'b' : 'd'}${List.filled(50, 'y').join()}o.loki', 'port':24201 + side}
        : {'route':route.name, 'endpoint':convert.base64Url.encode(Uint8List.fromList(List.filled(1780, side + 1))).replaceAll('=', '')})!;
    final lease = _OverlayReservation(fixture, endpoint, callId, generation);
    fixture.leases[endpoint.value] = lease;
    return lease;
  }
}
class _OverlayReservation implements OverlayCallReservation {
  _OverlayReservation(this.fixture, this.endpoint, this.callId, this.generation)
      : wire = PeerWire(endpoint.transport);
  final _OverlayFixture fixture;
  final String callId, generation;
  @override final OverlayCallEndpoint endpoint;
  final PeerWire wire;
  @override bool get live => wire.live;
  @override Future<OverlayMediaDatagrams?> connect(OverlayCallEndpoint remote) async {
    final other = fixture.leases[remote.value];
    if (!live || other == null || !other.live || identical(other, this) ||
        other.callId != callId || other.generation != generation ||
        other.endpoint.transport != endpoint.transport || other.endpoint.port != remote.port) { return null; }
    wire.peer = other.wire;
    other.wire.peer = wire;
    return wire;
  }
  @override void revoke() { wire.revoke(); }
}

class _LoopRtc implements RtcLink {
  late _LoopRtc other;
  late void Function(Uint8List) receive;
  late void Function(bool) connection;
  bool started = false, closed = false, reject = false, opened = false;
  bool stall = false, dropFrames = false;
  Completer<void>? gathering;
  RtcOptions? options;
  final sent = <Uint8List>[];
  static final directSdp = sdp
      .replaceFirst('192.168.1.25', '2606:4700:4700::1111')
      .replaceFirst('typ relay', 'typ host');
  static const sdp =
      'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 192.168.1.25 10001 typ relay\r\n';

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
    await gathering?.future;
    if (reject) throw StateError('unreachable');
    return config.direct ? directSdp : sdp;
  }

  @override
  Future<void> answer(String description) async {
    expect(description, options!.direct ? directSdp : sdp);
    if (stall) return;
    opened = other.opened = true;
    connection(true);
    other.connection(true);
  }

  @override
  Future<bool> send(Uint8List frame) async {
    if (closed || other.closed) return false;
    sent.add(frame);
    if (!dropFrames) other.receive(frame);
    return true;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _NoSmpMailbox extends Mailbox {
  @override
  Future<int> join(String link, {String? host}) async => throw StateError('SMP unavailable');
}

class _VerifiedAlertMesh extends _AlertMesh {
  @override
  bool get devCrypto => false;
  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async {
    final bytes = await super.signalSeal(tag, plaintext);
    return bytes..[0] = 1;
  }
  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
      Uint8List payload) => super.signalOpen(Uint8List.fromList(payload)..[0] = 0xee);
}

class _AlertMesh extends StableMesh implements RelayCallAlerts {
  final alerts = <(String, String, String, String?)>[];
  Future<void> Function()? afterEndOpened;
  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) async {
    final result = await super.signalOpen(payload);
    final hook = afterEndOpened;
    if (hook != null) {
      final message = convert.jsonDecode(convert.utf8.decode(result.plaintext));
      if (message is Map &&
          message['t'] == 'rtcCall' &&
          message['k'] == 'end') {
        afterEndOpened = null;
        await hook();
      }
    }
    return result;
  }

  @override
  bool get supportsRelayAlerts => true;
  @override
  Future<void> relayCallAlert(
    String peer,
    String id,
    String phase,
    String? title,
    int remaining,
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

class _Journal extends MemoryRawStore {
  bool denyHistory = false;
  bool denyRecovery = false;
  bool fail = false;
  final failures = <String>{};
  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (denyHistory && store == 'messages') {
      throw StateError('history unavailable');
    }
    if (denyRecovery && store == 'kv' && key.contains('/recovery/')) {
      throw StateError('recovery unavailable');
    }
    if (fail &&
        store == 'kv' &&
        (key.contains('/inbox/') || key.contains('/overflow/'))) {
      failures.add(key);
      throw StateError('journal unavailable');
    }
    await super.put(store, key, value, idx: idx);
  }
}

void main() {
  test('224 direct probes back off on stable Tor and cap the wait', () {
    for (final lowPower in [false, true]) {
      final delays = [
        for (final n in [0, 1, 2, 100])
          reserveProbeDelayMs(attempts: n, lowPower: lowPower),
      ];
      expect(delays, lowPower
          ? [90000, 180000, 180000, 180000]
          : [45000, 90000, 180000, 180000]);
    }
  });

  late _Journal disk;
  late User a, b;
  late _Audio voiceA, voiceB;
  late _Camera cameraA, cameraB;
  final cores = <Core>[];
  setUp(() {
    nodes.clear();
    cores.clear();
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
    _Camera camera, {
    MemoryRawStore? raw,
    SimplexChat? client,
    RtcLink Function()? rtc,
    TorGateway? gateway,
    bool verified = false,
    bool strict = false,
    OverlayCallProvider? overlayProvider,
    RelayDial? callDial,
  }) async {
    final mesh = verified ? _VerifiedAlertMesh() : _AlertMesh();
    final core = Core(
      mesh: mesh,
      raw: raw ?? MemoryRawStore(),
      notifier: (_) {},
      timing: {...timing, 'callHold': 300, 'callRing': 8000},
      relayAdapter: callDial == null ? null : FixtureAdapter(callDial),
      legacyRouteAdapters: !strict && callDial == null,
      mobileFactory: client == null ? null : () async => client,
      rtcFactory: rtc,
      overlayCallProvider: overlayProvider,
      torGateway: gateway ?? (client is Mailbox ? MailboxGateway() : null),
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

  void network(User user, String kind, int generation) =>
      user.mesh.emit('networkRoute', {'kind': kind, 'generation': generation});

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

  if (Platform.environment['TEST_CALL_SMP'] == '1') {
    test(
      'recent calls with native SMP signaling and simulated media',
      () async {
        final env = Platform.environment;
        final address = File(env['TEST_SMP_FILE']!).readAsStringSync().trim();
        if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(address)) {
          fail('Private loopback only');
        }
        final dir = await Directory.systemTemp.createTemp('calls-smp');
        addTearDown(() async {
          for (final core in cores) {
            await core.close();
          }
          cores.clear();
          await dir.delete(recursive: true);
        });
        Future<LocalEngine> open(String name) async => LocalEngine(
          await NativeSimplex.open(
            '${dir.path}/$name',
            hex(random(32)),
            library: env['TEST_SIMPLEX_LIB']!,
          ),
          address,
        );
        final left = _LoopRtc(), right = _LoopRtc();
        left.other = right;
        right.other = left;
        a = await make(
          'Mara',
          voiceA,
          cameraA,
          gateway: MailboxGateway(),
          client: await open('a'),
          rtc: () => left,
        );
        b = await make(
          'Ana',
          voiceB,
          cameraB,
          gateway: MailboxGateway(),
          client: await open('b'),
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
          u.core.rtc.approveDirectCall = (peers) async => true;
        }
        await waitFor(
          () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
          18000,
        );
        for (final (u, peer) in [(a, b), (b, a)]) {
          u.mesh.offline = true;
          u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
        }
        await waitFor(
          () =>
              a.state.neighbors.isEmpty &&
              b.state.neighbors.isEmpty &&
              a.core.rtc.available(b.id) &&
              b.core.rtc.available(a.id),
        );
        await call();
        expect(a.state.call!['simplexCall'], isTrue);
        expect(b.state.call!['simplexCall'], isTrue);
        voiceA.say(7);
        voiceB.say(8);
        await waitFor(
          () => voiceA.played.contains(8) && voiceB.played.contains(7),
        );
        a.core.calls.video!.toggle();
        await waitFor(() => b.core.calls.video!.remote.value != null);
        expect(cameraB.starts, 0);
        a.core.hangUp();
        await waitFor(() => b.state.call?.status == 'ended', 6000);
        for (final (u, peer, dir) in [(a, b, 'out'), (b, a, 'in')]) {
          await u.core.db.waitForMessage(u.state.msgs(peer.id)!.last.id);
          final row = (await u.core.db.recentCalls()).single;
          expect(row['chatId'], peer.id);
          final entry = row['callRecord'] as Map;
          expect(entry['dir'], dir);
          expect(entry['video'], true);
          expect(entry['reason'], 'ended');
        }
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }

  for (final video in [false, true]) {
    test('198 verified mobile call cannot bypass SMP video=$video', () async {
      final broker = RelayFixture();
      await broker.start();
      addTearDown(broker.close);
      final left = _LoopRtc(), right = _LoopRtc();
      left.other = right;
      right.other = left;
      Future<WebSocket> dial(String url) => broker.connect();
      a = await make('Ada', voiceA, cameraA, verified: true, client: _NoSmpMailbox(),
          rtc: () => left, callDial: dial);
      b = await make('Ana', voiceB, cameraB, verified: true, client: _NoSmpMailbox(),
          rtc: () => right, callDial: dial);
      network(a, 'mobile', 1);
      network(b, video ? 'wifi' : 'mobile', 1);
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      for (final (u, other) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.neighbors.clear();
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        await waitFor(() => u.core.neighborOf(other.id, null) == null, 2000);
        await u.core.setVerified(other.id, 'manual');
        await u.core.mobile.enable(await u.core.mobile.policy());
        u.core.rtc.approveDirectCall = (peers) async => peers.single == other.id;
        expect(u.core.mobile.paired(other.id), false);
      }
      expect(a.core.relayConnected(b.id), false);
      expect(a.core.callAccess(b.id)?.ready, isNot(true));
      expect(left.started || right.started, false);
      expect(b.state.call, isNull);
    });
  }

  test('verified private route cannot signal video without SMP pairing', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final slots = <String, String>{};
      final opened = <Map>[];
      final boxes = <String, List<Uint8List>>{};
      final targets = <String, String>{};
      binary.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'public') {
          return slots.putIfAbsent(
            args['slot'],
            () => (slots.isEmpty ? 'a' : 'b') * 64,
          );
        }
        if (call.method == 'open') {
          opened.add(args);
          targets[args['own']] = args['peer'];
          boxes[args['own']] = [];
          return args['own'];
        }
        final handle = args['handle'];
        if (call.method == 'send') {
          boxes[targets[handle]]!.add(args['frame']);
        }
        if (call.method == 'read') return boxes[handle]!.toList();
        if (call.method == 'consume') boxes[handle]!.removeAt(0);
        return true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));

      final left = _LoopRtc(), right = _LoopRtc();
      left.other = right;
      right.other = left;
      a = await make('Ada', voiceA, cameraA, verified: true, client: _NoSmpMailbox(), rtc: () => left);
      b = await make('Ana', voiceB, cameraB, verified: true, client: _NoSmpMailbox(), rtc: () => right);
      network(a, 'wifi', 1);
      network(b, 'wifi', 1);
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      for (final (u, other) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.neighbors.clear();
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        await waitFor(() => u.core.neighborOf(other.id, null) == null, 2000);
        expect(u.core.neighborOf(other.id, null), isNull);
      }
      for (final (u, other) in [(a, b), (b, a)]) {
        await u.core.setVerified(other.id, 'manual');
        await u.core.mobile.enable(await u.core.mobile.policy());
        u.core.rtc.approveDirectCall = (peers) async => peers.single == other.id;
        await expectLater(u.core.mobile.connectNostr(other.id, (u == a ? 'a' : 'b') * 64,
            'wss://relay.invalid', (u == a ? 'b' : 'a') * 64, false, () => true), throwsStateError);
        expect(u.core.mobile.paired(other.id), false);
        expect(u.core.callAccess(other.id)?.privateReady, isNot(true));
      }
      expect(opened, isEmpty);
      expect(a.core.rtc.available(b.id), false);
      expect(b.state.call, isNull);
      expect(left.started || right.started, false);
  });

  for (final video in [false, true]) {
    test('204 automatic contact pairing supports calls across networks video=$video', () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final left = _LoopRtc(), right = _LoopRtc();
      left.other = right;
      right.other = left;
      a = await make('Ada', voiceA, cameraA, client: x, rtc: () => left);
      b = await make('Ana', voiceB, cameraB, client: y, rtc: () => right);
      network(a, 'wifi', 1);
      network(b, 'wifi', 1);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      for (final (u, peer) in [(a, b), (b, a)]) {
        await u.core.setVerified(peer.id, 'manual');
        await u.core.mobile.enable(await u.core.mobile.policy());
        u.core.rtc.approveDirectCall = (peers) async => peers.single == peer.id;
      }
      connect(a.mesh, b.mesh);
      await waitFor(() => a.core.rtc.available(b.id) &&
          b.core.rtc.available(a.id), 18000);
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      }
      final switched = video ? a : b;
      network(switched, 'mobile', 2);
      await waitFor(() => switched.core.internet.path == InternetPath.mobile &&
          a.core.rtc.available(b.id) && b.core.rtc.available(a.id));
      if (video) {
        await a.core.startVideoCall(b.id);
      } else {
        await a.core.startCall(b.id);
      }
      await waitFor(() => b.state.call?.status == 'ringing', 6000);
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.status == 'active' &&
          b.state.call?.status == 'active', 6000);
      expect(left.started && right.started, true);
      a.core.hangUp();
    }, timeout: const Timeout(Duration(seconds: 45)));
  }

  for (final video in [false, true]) {
    test('214 zero routes, three queued messages and mobile call video=$video', () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final left = _LoopRtc(), right = _LoopRtc();
      left.other = right;
      right.other = left;
      a = await make('Ada', voiceA, cameraA, client: x, rtc: () => left);
      b = await make('Ana', voiceB, cameraB, client: y, rtc: () => right);
      network(a, 'mobile', 1);
      network(b, 'mobile', 1);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        await u.core.setVerified(peer.id, 'manual');
        u.core.timing['smpReview'] = 400;
        final key = 'smpFallback/${u.id}/${peer.id}';
        await u.core.db.put('kv', key, {'conn': 77, 'cursor': 42});
        await u.core.db.put('kv', '$key/route207', {
          'conn': 1, 'cursor': 0, 'native': 3, 'ik': u.core.contactOf(peer.id)!.ik,
        });
        await u.core.mobile.enable(await u.core.mobile.policy());
        u.core.rtc.approveDirectCall = (peers) async => peers.single == peer.id;
        await waitFor(() => u.core.mobile.monitorRoute(peer.id) == 'pair212');
        expect(u.core.mobile.torReady, true);
        expect(u.core.mobile.routeCount(peer.id), 0);
        expect(u.core.mobile.routeDetail(peer.id), 'checkpoint214');
        expect(u.core.rtc.directReady(peer.id), false);
        expect(u.core.rtc.reserveReady(peer.id), false);
      }
      final pending = <Msg>[];
      for (var i = 0; i < 3; i++) {
        pending.add(await a.core.sendText(b.id, 'pending 214 $i'));
      }
      expect(a.core.mobile.queuedFor(b.id), 3);
      expect(a.core.mobile.pendingReason(b.id, pending.first), 'pair212');
      expect(a.core.mobile.confirmedRecently(b.id), false);
      expect(left.started || right.started, false);
      // The pinned native contact returns, with no LAN or new invitation.
      x.linked = y.linked = true;
      await waitFor(() => pending.every((m) => m.status == 'delivered'), 20000);
      for (final m in pending) {
        expect(m['deliveredViaTor'], true);
        expect(b.state.msgs(a.id)!.where((row) => row.text == m.text), hasLength(1));
      }
      expect(a.core.mobile.confirmedRecently(b.id), true);
      expect(a.core.mobile.queuedFor(b.id), 0);
      final original = await a.core.db.get('kv', 'smpFallback/${a.id}/${b.id}') as Map;
      expect(original['conn'], 77);
      expect(original['cursor'], 42);
      if (video) {
        await a.core.startVideoCall(b.id);
      } else {
        await a.core.startCall(b.id);
      }
      await waitFor(() => b.state.call?.status == 'ringing', 8000);
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.status == 'active' &&
          b.state.call?.status == 'active', 8000);
      expect(left.started && right.started, true);
      a.core.hangUp();
    }, timeout: const Timeout(Duration(seconds: 60)));
  }

  test('218 repeated calls retire links and deliver fresh audio both ways', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    var left = _LoopRtc(), right = _LoopRtc();
    left.other = right;
    right.other = left;
    a = await make('Ada', voiceA, cameraA, client: x, rtc: () => left);
    b = await make('Ana', voiceB, cameraB, client: y, rtc: () => right);
    for (final u in [a, b]) {
      u.mesh.offline = true;
      network(u, 'mobile', 1);
      await waitFor(() => u.core.internet.path == InternetPath.mobile);
      await u.core.mobile.enable(await u.core.mobile.policy(), invitation: true);
      u.core.rtc.approveDirectCall = (peers) async => true;
    }
    await b.core.addContactFromLink(await a.core.mobile.contactInvitation());
    await waitFor(() => a.core.rtc.available(b.id) &&
        b.core.rtc.available(a.id), 18000);

    for (var i = 0; i < 100; i++) {
      if (i > 0) {
        left = _LoopRtc();
        right = _LoopRtc();
        left.other = right;
        right.other = left;
      }
      await call();
      voiceA.say(i + 1);
      voiceB.say(i + 101);
      await waitFor(() => voiceA.played.contains(i + 101) &&
          voiceB.played.contains(i + 1), 5000);
      for (final phone in [a, b]) {
        final report = phone.core.rtc.torReport!;
        expect(report['firstVoiceFrameMs'], greaterThanOrEqualTo(0));
        expect(report['setupRequests'], isA<int>());
        expect(report['quickRepairsCurrent'], isA<int>());
        expect(report['waitingForRoute'], isA<bool>());
        expect(report.toString(), isNot(contains(phone.id)));
      }
      (i.isEven ? a : b).core.hangUp();
      await waitFor(() => a.state.call == null && b.state.call == null &&
          left.closed && right.closed, 5000);
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('203 one ordinary invitation enables messages and calls without a second pairing', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _LoopRtc(), right = _LoopRtc();
    left.other = right;
    right.other = left;
    a = await make('Ada', voiceA, cameraA, client: x, rtc: () => left);
    b = await make('Ana', voiceB, cameraB, client: y, rtc: () => right);
    for (final u in [a, b]) {
      u.mesh.offline = true;
      network(u, 'mobile', 1);
      await waitFor(() => u.core.internet.path == InternetPath.mobile);
      await u.core.mobile.enable(await u.core.mobile.policy(), invitation: true);
      u.core.rtc.approveDirectCall = (peers) async => true;
    }
    await b.core.addContactFromLink(await a.core.mobile.contactInvitation());
    await waitFor(() => a.core.rtc.available(b.id) &&
        b.core.rtc.available(a.id), 18000);
    for (final (u, peer) in [(a, b), (b, a)]) {
      expect(u.core.mobile.contactStatus(peer.id), 'mobileReady');
      expect(u.core.mobile.pendingInvites, 0);
      expect(u.core.callAccess(peer.id)?.ready, true);
    }
    final m = await b.core.sendText(a.id, 'one connection');
    await waitFor(() => m.status == 'delivered', 10000);
    expect(m['deliveredViaTor'], true);
    await call();
    a.core.hangUp();
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('194 existing contacts pair without LAN, recover audio and confirm a visible message', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _LoopRtc(), right = _LoopRtc();
    left.other = right;
    right.other = left;
    a = await make('Ada', voiceA, cameraA, client: x, rtc: () => left);
    b = await make('Ana', voiceB, cameraB, client: y, rtc: () => right);
    network(a, 'wifi', 1);
    network(b, 'wifi', 1);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    for (final (u, other) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      network(u, 'mobile', 2);
      await waitFor(() => u.core.internet.path == InternetPath.mobile);
      await u.core.mobile.enable(await u.core.mobile.policy());
      expect(u.core.rtc.needsPairing(other.id), true);
      u.core.rtc.approveDirectCall = (peers) async => peers.single == other.id;
    }
    final link = await a.core.rtc.invitation(b.id);
    await expectLater(a.core.rtc.acceptInvitation(b.id, link), throwsA(anything));
    expect(a.core.mobile.paired(b.id), false);
    await b.core.rtc.acceptInvitation(a.id, link);
    await waitFor(() => a.core.rtc.available(b.id) &&
        b.core.rtc.available(a.id), 18000);
    final m = await a.core.sendText(b.id, '194');
    await waitFor(() => m.status == 'delivered', 10000);
    expect(m['readByPeer'], isNot(true));
    final sent = y.submissions.length;
    y.hold = true;
    b.core.markRead(a.id, visibleIds: {'${a.id}.${m.id}'});
    await waitFor(() => y.submissions.length > sent, 5000);
    expect(m['readByPeer'], isNot(true));
    y.hold = false;
    network(b, 'wifi', 3);
    await waitFor(() => m['readByPeer'] == true, 10000);
    await call();
    a.core.hangUp();
  }, timeout: const Timeout(Duration(seconds: 65)));

  for (final profiles in [
    (SecurityProfile.balanced, SecurityProfile.maximum),
    (SecurityProfile.maximum, SecurityProfile.balanced),
    (SecurityProfile.performance, SecurityProfile.balanced),
    (SecurityProfile.balanced, SecurityProfile.performance),
    (SecurityProfile.performance, SecurityProfile.maximum),
    (SecurityProfile.maximum, SecurityProfile.performance),
  ]) {
    test('241 protected profiles interoperate without any direct RTC: $profiles', () async {
      final x = torCallHarness(), y = torCallHarness();
      final left = _LoopRtc(), right = _LoopRtc();
      left.other = right;
      right.other = left;
      a = await make('Ada', voiceA, cameraA, client: x.client,
          rtc: () => left, gateway: x.gateway, strict: true);
      b = await make('Mar', voiceB, cameraB, client: y.client,
          rtc: () => right, gateway: y.gateway, strict: true);
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      await waitFor(() => a.state.outbox.isEmpty);
      final proxy = AudioProxy();
      await proxy.start();
      addTearDown(proxy.close);
      final directApprovals = <String>[];
      for (final (u, other, side, remote, profile) in [
        (a, b, x, y, profiles.$1), (b, a, y, x, profiles.$2),
      ]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        network(u, 'mobile', 2);
        side.box
          ..linked = true
          ..other = remote.box;
        await u.core.db.put('kv', 'smpFallback/${u.id}/${other.id}', {'conn': 1});
        u.core.rtc.audioControl = proxy;
        await u.core.changeSecurityProfile(profile);
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(() => u.core.mobile.torReady && u.core.mobile.available(other.id));
        u.core.rtc.approveDirectCall = (_) async {
          directApprovals.add(u.id);
          // No production profile is allowed to expose the Internet IP.
          return true;
        };
        expect(u.core.privateOnlineCalls, true);
        expect(u.core.rtc.directReady(other.id), false);
        expect(u.core.rtc.reserveReady(other.id), true);
      }
      final recovery = (profiles.$1 == SecurityProfile.balanced &&
              profiles.$2 == SecurityProfile.maximum) ||
          (profiles.$1 == SecurityProfile.performance &&
              profiles.$2 == SecurityProfile.balanced);
      // A video-call gesture already authorizes the caller's camera. The
      // fault scenarios start audio-only so camera activation is explicit
      // and the blackhole case genuinely has no prior camera consent.
      if (recovery) {
        await a.core.startCall(b.id);
      } else {
        await a.core.startVideoCall(b.id);
      }
      await waitFor(() => b.state.call?.status == 'ringing', 5000);
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.status == 'active' &&
          b.state.call?.status == 'active', 12000);
      expect(left.started || right.started, false);
      expect(a.state.call?['torTest'], true);
      expect(b.state.call?['torTest'], true);
      expect(directApprovals, isEmpty);
      voiceA.say(7);
      voiceB.say(8);
      await waitFor(() => voiceB.played.contains(7) && voiceA.played.contains(8));
      // Lose the whole authenticated transport in both a protected/protected
      // call and a mixed Performance/protected call. Resume the same call
      // without new consent, a new invitation, or any direct ICE connection.
      if (recovery) {
        final session = a.state.call!.id;
        await waitFor(() => proxy.sockets.length >= 4 &&
            a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
            b.state.call?['reserveRoute'] == 'Tor · Onion Video', 5000);
        final activeCameras = profiles.$1 == SecurityProfile.balanced;
        if (activeCameras) {
          a.core.calls.video!.toggle();
          await waitFor(() => b.core.calls.video!.remote.value != null, 5000);
          b.core.calls.video!.toggle();
          await waitFor(() => a.core.calls.video!.remote.value != null, 5000);
          expect(cameraA.starts, 1);
          expect(cameraB.starts, 1);
          proxy.cutAllMedia();
        } else {
          // A half-open path must recover even without a TCP EOF. Neither
          // user's camera has been approved in this call yet.
          expect(cameraA.starts + cameraB.starts, 0);
          proxy.blackholeAllMedia();
        }
        int connections(User u) =>
            u.core.rtc.torReport?['torConnections'] as int? ?? 0;
        // Keep real media flowing across the fault, so blackholing cannot
        // pass merely because an already-idle call hit the silence timer.
        final speech = Timer.periodic(const Duration(milliseconds: 150), (_) {
          voiceA.say(17);
          voiceB.say(18);
        });
        try {
          if (!activeCameras) {
            await waitFor(() => proxy.blackholedPackets > 0, 3000);
          }
          await waitFor(() => connections(a) >= 2 && connections(b) >= 2,
              20000);
          await waitFor(() => voiceB.played.contains(17) &&
              voiceA.played.contains(18), 5000);
        } finally {
          speech.cancel();
        }
        await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
            b.state.call?['reserveRoute'] == 'Tor · Onion Video', 8000);
        if (!activeCameras) {
          expect(proxy.blackholedPackets, greaterThan(0));
          expect(cameraA.starts + cameraB.starts, 0);
        }
        // Verify actual fresh two-way video frames, not just a path label.
        // Explicitly stop and re-enable cameras to preserve user consent;
        // the recovered route must not start a previously unused camera.
        a.core.calls.video!.stop();
        b.core.calls.video!.stop();
        await waitFor(() => a.core.calls.video!.remote.value == null &&
            b.core.calls.video!.remote.value == null &&
            a.state.call?['reconnecting'] != true &&
            b.state.call?['reconnecting'] != true, 5000);
        a.core.calls.video!.toggle();
        await waitFor(() => b.core.calls.video!.remote.value != null, 5000);
        b.core.calls.video!.toggle();
        await waitFor(() => a.core.calls.video!.remote.value != null, 5000);
        expect(a.state.call?.id, session);
        expect(b.state.call?.id, session);
        expect(a.core.rtc.torReport?['mode'], 'Tor only');
        expect(b.core.rtc.torReport?['mode'], 'Tor only');
        expect(left.started || right.started, false);
        expect(directApprovals, isEmpty);
      }
      final message = await a.core.sendText(b.id, 'Protected message');
      await waitFor(() => message.status == 'delivered', 10000);
      expect(message['deliveredViaTor'], true);
      expect(left.started || right.started, false);
      proxy.expectHangup();
      a.core.hangUp();
      await waitFor(() => b.state.call == null || b.state.call?.status == 'ended');
    }, timeout: const Timeout(Duration(seconds: 65)));
  }

  for (final (profile, expected) in [
    (SecurityProfile.performance, PrivateTransport.veilid),
    (SecurityProfile.balanced, PrivateTransport.lokinet),
  ]) {
    test('241 authenticated overlay media integration and Tor failover: ${expected.name}', () async {
      final x = torCallHarness(), y = torCallHarness();
      final left = _LoopRtc(), right = _LoopRtc();
      left.other = right; right.other = left;
      final fixture = _OverlayFixture();
      a = await make('Ada', voiceA, cameraA, client: x.client,
          rtc: () => left, gateway: x.gateway, strict: true, overlayProvider: fixture.provider(0));
      b = await make('Mar', voiceB, cameraB, client: y.client,
          rtc: () => right, gateway: y.gateway, strict: true, overlayProvider: fixture.provider(1));
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      await waitFor(() => a.state.outbox.isEmpty);
      final proxy = AudioProxy();
      await proxy.start();
      addTearDown(proxy.close);
      for (final (u, other, side, remote, selected) in [
        (a, b, x, y, SecurityProfile.performance), (b, a, y, x, profile),
      ]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        network(u, 'mobile', 2);
        side.box..linked = true..other = remote.box;
        await u.core.db.put('kv', 'smpFallback/${u.id}/${other.id}', {'conn':1});
        u.core.rtc.audioControl = proxy;
        await u.core.changeSecurityProfile(selected);
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(() => u.core.mobile.torReady && u.core.mobile.available(other.id));
      }
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing', 5000);
      await b.core.acceptCall();
      await waitFor(() => a.state.call?.status == 'active' && b.state.call?.status == 'active', 12000);
      final session = a.state.call!.id;
      await waitFor(() => a.core.rtc.torReport?['verifiedOverlayMedia'] == expected.name &&
          b.core.rtc.torReport?['verifiedOverlayMedia'] == expected.name, 15000);
      expect(left.started || right.started, false);
      expect(cameraA.starts + cameraB.starts, 0);
      voiceA.say(71); voiceB.say(72);
      await waitFor(() => voiceB.played.contains(71) && voiceA.played.contains(72));
      int count(User u, String name) => u.core.rtc.torReport?[name] as int? ?? 0;
      expect(count(a,'overlayTxAudio'), greaterThan(0));
      expect(count(b,'overlayTxAudio'), greaterThan(0));
      expect(count(a,'overlayRxAudio'), greaterThan(0));
      expect(count(b,'overlayRxAudio'), greaterThan(0));
      await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
          b.state.call?['reserveRoute'] == 'Tor · Onion Video', 8000);
      a.core.calls.video!.toggle();
      await waitFor(() => b.core.calls.video!.remote.value != null, 8000);
      b.core.calls.video!.toggle();
      await waitFor(() => a.core.calls.video!.remote.value != null, 8000);
      expect(count(a,'overlayTxVideo'), greaterThan(0));
      expect(count(b,'overlayTxVideo'), greaterThan(0));
      expect(count(a,'overlayRxVideo'), greaterThan(0));
      expect(count(b,'overlayRxVideo'), greaterThan(0));
      fixture.blackhole();
      final speech = Timer.periodic(const Duration(milliseconds: 150), (_) {
        voiceA.say(81); voiceB.say(82);
      });
      try {
        await waitFor(() => a.core.rtc.torReport?['verifiedOverlayMedia'] == null &&
            b.core.rtc.torReport?['verifiedOverlayMedia'] == null, 10000);
        await waitFor(() => voiceB.played.contains(81) && voiceA.played.contains(82), 5000);
      } finally { speech.cancel(); }
      expect(a.state.call?.id, session); expect(b.state.call?.id, session);
      expect(left.started || right.started, false);
      expect(a.state.call?['reconnecting'], isNot(true));
      expect(b.state.call?['reconnecting'], isNot(true));
      final msg = await a.core.sendText(b.id, 'Protected after media fallback');
      await waitFor(() => msg.status == 'delivered', 10000);
      expect(msg['deliveredViaTor'], true);
      proxy.expectHangup();
      a.core.hangUp();
      await waitFor(() => b.state.call == null || b.state.call?.status == 'ended');
      expect(fixture.leases.values.every((lease) => !lease.live), true);
    }, timeout: const Timeout(Duration(seconds: 65)));
  }

  for (final mode in ['allow', 'decline', 'tls', 'hot', 'hotOneSided', 'onion', 'onionAckLoss', 'forced', '236 lost onion offer', 'forcedOffline', '227 video recovery', '230 delayed video EOF']) {
  test(
    'direct 190 Maximum Tor signaling and isolated chat: $mode',
    () async {
      final x = torCallHarness(), y = torCallHarness();
      final left = _LoopRtc(), right = _LoopRtc();
      final replacementA = _LoopRtc(), replacementB = _LoopRtc();
      replacementA.other = replacementB;
      replacementB.other = replacementA;
      left.other = right;
      right.other = left;
      a = await make(
        'Ada',
        voiceA,
        cameraA,
        client: x.client,
        rtc: () => mode.startsWith('onion') || left.started ? replacementA : left,
        gateway: x.gateway,
      );
      b = await make(
        'Mar',
        voiceB,
        cameraB,
        client: y.client,
        rtc: () => right.started ? replacementB : right,
        gateway: y.gateway,
      );
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      await waitFor(() => a.state.outbox.isEmpty);
      final approved = <String>[];
      for (final (u, other, side, remote) in [(a, b, x, y), (b, a, y, x)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        network(u, 'mobile', 2);
        side.box
          ..linked = true
          ..other = remote.box;
        await u.core.db.put('kv', 'smpFallback/${u.id}/${other.id}', {
          'conn': 1,
        });
        await u.core.changeSecurityProfile(SecurityProfile.maximum);
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(
          () => u.core.mobile.torReady && u.core.mobile.available(other.id),
        );
        expect(side.port(), 9150);
        expect(u.core.canCall(u.state.contact(other.id)), false);
        u.core.rtc.approveDirectCall = (peers) async {
          approved.addAll(peers);
          return peers.single == other.id && (mode != 'decline' || u == a);
        };
        if (mode == 'tls') {
          await expectLater(
            u.core.rtc.configure(other.id, RtcOptions.turn('turn:relay.example:3478', 'client', 'test')),
            throwsFormatException,
          );
          await expectLater(
            u.core.rtc.configure(other.id, RtcOptions.turn('turns:relay.example:443', 'client', 'test')),
            throwsFormatException,
          );
        }
        expect(u.core.canCall(u.state.contact(other.id)), true);
        expect(u.core.xftp.available(other.id), false);
        await expectLater(
          u.core.rtc.setChatAllowed(other.id, true),
          throwsStateError,
        );
      }
      final lostOffer = mode == '236 lost onion offer';
      final forcedTor = mode == 'forced' || lostOffer;
      var audioOffers = 0, videoOffers = 0;
      if (lostOffer) {
        b.mesh.sealHook = (tag, bytes) async {
          final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
          if (msg['k'] == 'path192' && ++audioOffers == 1) {
            throw StateError('first audio offer failed before submission');
          }
          if (msg['k'] == 'video193' && msg['onion'] != null && ++videoOffers == 1) {
            throw StateError('first video offer failed before submission');
          }
          return b.mesh.sig.signalSeal(tag, bytes);
        };
      }
      final delayedEof = mode == '230 delayed video EOF';
      final recoverVideo = mode == '227 video recovery' || delayedEof;
      final proxy = AudioProxy(allowReset: mode == 'onionAckLoss');
      await proxy.start();
      addTearDown(proxy.close);
      a.core.rtc.audioControl = b.core.rtc.audioControl = proxy;
      if (mode == 'forcedOffline') {
        a.core.rtc.armTorTest(true);
        network(a, 'none', 3);
        await waitFor(() => !a.core.mobile.torReady);
        await expectLater(a.core.startCall(b.id), throwsA(isA<RipploError>()));
        expect(a.state.call, isNull);
        expect(b.state.call, isNull);
        expect(left.started || right.started, false);
        expect(proxy.polls, 0);
        return;
      }
      if (forcedTor || recoverVideo) a.core.rtc.armTorTest(true);
      if (mode == 'onion' || mode.startsWith('hot') || forcedTor ||
          mode == 'onionAckLoss' || recoverVideo) {
        right.reject = mode == 'onion' || mode == 'onionAckLoss';
        if (mode == 'onionAckLoss') {
          var dropped = false;
          a.mesh.sealHook = (tag, bytes) async {
            final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
            if (msg['k'] == 'ack192' && !dropped) {
              dropped = true;
              throw StateError('lost first reserve confirmation');
            }
            return a.mesh.sig.signalSeal(tag, bytes);
          };
          await a.core.startCall(b.id);
          await waitFor(() => b.state.call?.status == 'ringing', 5000);
          await b.core.acceptCall();
          await waitFor(() => a.state.call?.status == 'active' &&
              b.state.call?.status == 'active', 12000);
          expect(dropped, true);
          a.mesh.sealHook = null;
        } else {
          await call();
        }
        if (mode.startsWith('hot')) {
          expect(left.opened && right.opened, true);
          left.connection(false);
          if (mode == 'hot') right.connection(false);
        }
        expect(approved, [b.id, a.id]);
        expect(cameraA.starts + cameraB.starts, 0);
        await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
            b.state.call?['reserveRoute'] == 'Tor · Onion Video', 5000);
        a.core.calls.video!.toggle();
        await waitFor(() => b.core.calls.video!.remote.value != null, 5000);
        expect(cameraB.starts, 0);
        b.core.calls.video!.toggle();
        await waitFor(() => a.core.calls.video!.remote.value != null, 5000);
        voiceA.say(7);
        voiceB.say(8);
        await waitFor(() => voiceB.played.contains(7) && voiceA.played.contains(8));
        if (lostOffer) {
          expect(audioOffers, 2);
          expect(videoOffers, 2);
          expect(b.core.rtc.torReport!['audioOfferAttempts'], 2);
          expect(b.core.rtc.torReport!['visualSignalAttempts'], 2);
          expect(cameraA.starts, 1);
          expect(cameraB.starts, 1);
          proxy.expectHangup();
          a.core.hangUp();
          await waitFor(() => proxy.removed == 2);
          return;
        }
        if (recoverVideo) {
          final session = a.state.call!.id!;
          final speaking = Timer.periodic(const Duration(milliseconds: 250), (_) {
            voiceA.say(10);
            voiceB.say(11);
          });
          addTearDown(speaking.cancel);
          for (var loss = 1; loss <= 3; loss++) {
            if (delayedEof && loss == 3) break;
            // The first loopback tunnel carries audio. Cut only the most
            // recent video tunnel, including both ends of the proxy.
            proxy.cutVideo();
            await waitFor(() => cameraA.stops == loss &&
                cameraB.stops == loss && proxy.removed == loss, 4000);
            for (final u in [a, b]) {
              expect(u.state.call?.id, session);
              expect(u.state.call?['reserveRoute'], 'Tor · Onion Audio');
              expect(u.core.calls.video!.remote.value, isNull);
            }
            final heard = voiceB.played.length;
            await waitFor(() => voiceB.played.length > heard);
            if (loss == 3) break;
            await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
                b.state.call?['reserveRoute'] == 'Tor · Onion Video', 8000);
            expect(cameraA.starts, loss);
            expect(cameraB.starts, loss);
            a.core.calls.video!.toggle();
            b.core.calls.video!.toggle();
            await waitFor(() => a.core.calls.video!.remote.value != null &&
                b.core.calls.video!.remote.value != null, 4000);
          }
          if (delayedEof) {
            // Both the original recipient and the caller can see the
            // failure first. Delay EOF until every announcement was sent.
            for (final callerFirst in [true, false]) {
              final first = callerFirst ? a : b;
              final latePeer = callerFirst ? b : a;
              final opened = proxy.sockets.length;
              final release = proxy.splitVideo(callerFirst: callerFirst);
              await waitFor(() => first.core.rtc.canRetryTorVideo, 4000);
              expect(latePeer.core.rtc.canRetryTorVideo, false);
              var sent = 0;
              first.mesh.sealHook = (tag, bytes) async {
                final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
                if (msg['k'] == 'video193') sent++;
                return first.mesh.sig.signalSeal(tag, bytes);
              };
              expect(first.core.rtc.retryTorVideo(session), true);
              await waitFor(() => latePeer.core.rtc.torReport!['torVideoDeferred'] == true);
              await waitFor(() => sent == 3, 9000);
              await pause(250);
              first.mesh.sealHook = null;
              expect(latePeer.state.call?['reserveRoute'], 'Tor · Onion Video');
              expect(latePeer.core.rtc.torReport!['torVideoDeferred'], true);
              expect(proxy.sockets.length, opened);
              final heard = voiceB.played.length;
              release();
              await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
                  b.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
                  proxy.sockets.length == opened + 2, 5000);
              await waitFor(() => voiceB.played.length > heard);
              for (final u in [a, b]) {
                final report = u.core.rtc.torReport!;
                expect(report['torVideoDeferred'], false);
                expect(report['torVideoRetrying'], false);
                expect(report['torConnections'], 1);
                expect(report['torAudioDrops'], 0);
                expect(report['torVideoManual'], callerFirst ? 1 : 2);
                expect(u.state.call?.id, session);
              }
              expect(cameraA.starts, 3);
              expect(cameraB.starts, 3);
              expect(cameraA.stops, 3);
              expect(cameraB.stops, 3);
            }
            speaking.cancel();
            proxy.expectHangup();
            a.core.hangUp();
            await waitFor(() => proxy.removed == 6);
            return;
          }
          a.core.calls.video!.toggle();
          await pause(150);
          expect(a.state.call?['cameraPending'], false);
          expect(a.state.call?['videoProblem'], 'callTorVideoLost');
          expect(cameraA.starts, 3);
          expect(a.core.rtc.torReport!['torConnections'], 1);
          expect(a.core.rtc.canRetryTorVideo, true);
          expect(a.core.rtc.retryTorVideo('old'), false);
          a.state.lockedCall = true;
          expect(a.core.rtc.retryTorVideo(session), false);
          a.state.lockedCall = false;
          // The remote side may not be ready to accept the first request.
          // Exercise the same bounded retry when submission itself fails.
          var requests = 0;
          a.mesh.sealHook = (tag, bytes) async {
            final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
            if (msg['videoRequest228'] != null && requests++ == 0) {
              throw StateError('lost video retry');
            }
            return a.mesh.sig.signalSeal(tag, bytes);
          };
          expect(a.core.rtc.retryTorVideo(session), true);
          expect(a.core.rtc.torReport!['torVideoRetrying'], true);
          expect(a.core.rtc.retryTorVideo(session), false);
          await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
              b.state.call?['reserveRoute'] == 'Tor · Onion Video', 9000);
          a.mesh.sealHook = null;
          expect(requests, greaterThanOrEqualTo(2));
          for (final u in [a, b]) {
            final report = u.core.rtc.torReport!;
            expect(report['torConnections'], 1);
            expect(report['torAudioDrops'], 0);
            expect(report['torVideoDrops'], 3);
            expect(report['torVideoRestores'], 3);
            expect(report['torVideoManual'], 1);
            expect(report['torVideoExhausted'], false);
            expect(u.core.rtc.canRetryTorVideo, false);
            expect(u.state.call?.id, session);
          }
          expect(cameraA.starts, 3);
          expect(cameraB.starts, 3);
          a.core.calls.video!.toggle();
          await waitFor(() => b.core.calls.video!.remote.value != null, 4000);
          expect(cameraB.starts, 3);
          // A manual reconnect does not replenish the automatic budget.
          // Either side may request another fresh video-only route.
          proxy.cutVideo();
          await waitFor(() => a.core.rtc.canRetryTorVideo &&
              b.core.rtc.canRetryTorVideo && proxy.removed == 4, 4000);
          var offers = 0;
          b.mesh.sealHook = (tag, bytes) async {
            final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
            if (msg['k'] == 'video193' && msg['videoRev'] != null && offers++ == 0) {
              throw StateError('lost replacement video route');
            }
            return b.mesh.sig.signalSeal(tag, bytes);
          };
          expect(b.core.rtc.retryTorVideo(session), true);
          await waitFor(() => a.state.call?['reserveRoute'] == 'Tor · Onion Video' &&
              b.state.call?['reserveRoute'] == 'Tor · Onion Video', 9000);
          b.mesh.sealHook = null;
          expect(offers, greaterThanOrEqualTo(2));
          expect(cameraA.starts, 4);
          expect(cameraB.starts, 3);
          expect(a.core.rtc.torReport!['torVideoRetrying'], false);
          expect(a.core.rtc.torReport!['torVideoManual'], 2);
          expect(b.core.rtc.torReport!['torVideoManual'], 2);
          final heard = voiceB.played.length;
          await waitFor(() => voiceB.played.length > heard);
          speaking.cancel();
          expect([left, right, replacementA, replacementB].any((l) => l.started), false);
          proxy.expectHangup();
          a.core.hangUp();
          await waitFor(() => proxy.removed == 6);
          expect(a.core.rtc.retryTorVideo(session), false);
          return;
        }
        final note = await a.core.sendText(b.id, 'private fallback');
        await waitFor(() => note.status == 'delivered', 10000);
        expect(note['deliveredViaTor'], true);
        final id = a.state.call?.id;
        network(b, 'wifi', 3);
        for (final u in [a, b]) {
          final report = u.core.rtc.torReport!;
          expect(report['automaticFallback'], mode != 'forced');
          expect(report['torConnections'], 1);
          expect(report['torSetupMs'], greaterThanOrEqualTo(0));
          expect(report['p2pReturns'], 0);
        }
        if (mode == 'forced') {
          expect(a.core.rtc.testArmed, isFalse);
          await waitFor(() => b.core.internet.path == InternetPath.wifi);
          await pause(500);
          expect([left, right, replacementA, replacementB].any((l) => l.started), false);
          for (final u in [a, b]) {
            final report = u.core.rtc.torReport!;
            expect(report['mode'], 'Tor only');
            expect(report['path'], 'Tor AV');
            for (final field in ['torAudioTx', 'torAudioRx', 'torVideoTx', 'torVideoRx']) {
              expect(report[field], greaterThan(0));
            }
            expect(report.toString(), isNot(contains(u.id)));
          }
          proxy.expectHangup();
          a.core.hangUp();
          await waitFor(() => proxy.removed == 2);
          expect(a.core.rtc.torReport!['onionOpened'], true);
          await a.core.db.waitForMessage(a.state.msgs(b.id)!.last.id);
          final row = (await a.core.db.recentCalls()).first;
          final quality = (row['callRecord'] as Map)['quality'] as Map;
          expect(quality['tor'], 1);
          expect(quality.values, everyElement(isA<int>()));
          expect(quality.toString(), isNot(contains(b.id)));
          return;
        }
        await waitFor(() => replacementA.opened && replacementB.opened, 8000);
        expect(a.state.call?.id, id);
        expect(a.state.call?['reserveRoute'], isNull);
        expect(b.state.call?['reserveRoute'], isNull);
        expect(approved, [b.id, a.id]);
        voiceA.say(9);
        await waitFor(() => voiceB.played.contains(9));
        for (final u in [a, b]) {
          expect(u.core.rtc.torReport!['p2pReturns'], 1);
          expect(u.core.rtc.torReport!['automaticFallback'], true);
          expect(u.core.rtc.torReport!['path'], 'P2P');
        }
        await waitFor(() => proxy.removed == 2);
        a.core.hangUp();
        return;
      }
      if (mode == 'decline') {
        await a.core.startVideoCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing', 3000);
        await b.core.acceptCall();
        expect(approved, [b.id, a.id]);
        expect(proxy.polls, 0);
        expect(left.started || right.started, false);
        expect(cameraA.starts + cameraB.starts, 0);
        return;
      }
      await call();
      expect(proxy.polls, 0);
      expect(approved, [b.id, a.id]);
      expect(left.options?.direct, true);
      voiceA.say(7);
      await waitFor(() => voiceB.played.contains(7));
      a.core.calls.video!.toggle();
      await waitFor(() => b.core.calls.video!.remote.value != null);
      for (final u in [a, b]) {
        expect(u.state.settings.readReceipts, isFalse);
        await u.core.saveSettings({'torReadReceipts': true});
      }
      final msg = await a.core.sendText(b.id, 'Tor only while talking');
      await waitFor(() => msg.status == 'delivered', 10000);
      expect(msg['deliveredViaTor'], true);
      expect(msg['deliveryRoute'], isNot('p2p'));
      expect(msg['readByPeer'], isNot(true));
      b.core.markRead(a.id, visibleIds: {'${a.id}.${msg.id}'});
      await waitFor(() => msg['readByPeer'] == true, 10000);
      await waitFor(() => b.core.chatOf(a.id)!['pendingReads'] == null, 10000);
      expect(x.port(), 9150);
      expect(y.port(), 9150);
      a.core.hangUp();
    },
    timeout: mode == '230 delayed video EOF' ? const Timeout(Duration(seconds: 55)) : null,
  );

  }

  test('209 video and audio use standby when both primary queues go silent', () async {
    final x = DualMailbox(), y = DualMailbox();
    x.other = y;
    y.other = x;
    final left = _LoopRtc(), right = _LoopRtc();
    left.other = right;
    right.other = left;
    a = await make('Ada', voiceA, cameraA, client: x, rtc: () => left);
    b = await make('Ana', voiceB, cameraB, client: y, rtc: () => right);
    network(a, 'mobile', 1);
    network(b, 'mobile', 1);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    x.linked = y.linked = true;
    for (final (u, peer) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      final key = 'smpFallback/${u.id}/${peer.id}';
      await u.core.db.put('kv', key, {'conn': 1});
      await u.core.db.put('kv', '$key/spares', {'other.local': 2});
      await u.core.db.put('kv', '$key/2', {'conn': 2});
      await u.core.mobile.enable(await u.core.mobile.policy());
      u.core.rtc.approveDirectCall = (peers) async => peers.single == peer.id;
      await waitFor(() => u.core.mobile.routeCount(peer.id) == 2 &&
          u.core.rtc.available(peer.id) && u.state.neighbors.isEmpty);
    }
    x.hold = y.hold = true;
    await a.core.startVideoCall(b.id);
    await waitFor(() => b.state.call?.status == 'ringing', 7000);
    expect(a.core.calls.retries, greaterThan(0));
    await b.core.acceptCall();
    await waitFor(() => a.state.call?.status == 'active' &&
        b.state.call?.status == 'active', 6000);
    expect(a.state.call!.id, b.state.call!.id);
    expect((b.mesh as _AlertMesh).alerts.where((e) => e.$3 == 'ringing'), hasLength(1));
    expect(x.spare, isNotEmpty);
    expect(y.spare, isNotEmpty);
    voiceA.say(71);
    voiceB.say(72);
    await waitFor(() => voiceA.played.contains(72) && voiceB.played.contains(71), 5000);
    await waitFor(() => b.core.calls.video!.remote.value != null, 6000);
    a.core.hangUp();
  });

  group('SimpleX WebRTC', () {
    late _LoopRtc left, right;
    late Mailbox x, y;
    setUp(() async {
      left = _LoopRtc();
      right = _LoopRtc();
      left.other = right;
      right.other = left;
      x = Mailbox();
      y = _Paged()..usePages = false;
      x.other = y;
      y.other = x;
      a = await make('Mara', voiceA, cameraA, client: x, rtc: () => left);
      disk = _Journal();
      b = await make(
        'Ana',
        voiceB,
        cameraB,
        raw: disk,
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
        expect(u.core.rtc.options(other.id)?.direct, isTrue);
        expect(u.core.rtc.chatAllowed(other.id), isFalse);
        u.core.rtc.approveDirectCall = (peers) async =>
            peers.length == 1 && peers.single == other.id;
        expect(u.core.rtc.available(other.id), true);
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
        network(u, 'mobile', 2);
      }
      await waitFor(
        () =>
            a.state.neighbors.isEmpty &&
            b.state.neighbors.isEmpty &&
            a.core.rtc.available(b.id) &&
            b.core.rtc.available(a.id),
      );
    });

    test('210 media reports measured loss only while packets arrive', () async {
      await call();
      voiceA.say(71);
      await waitFor(() => voiceB.played.contains(71), 5000);
      await waitFor(() => b.state.call?.stats?['lossPercent'] == 0, 4000);
      await waitFor(() => b.state.call?.stats?['lossPercent'] == null, 4000);
      expect(b.state.call?.status, 'active');
    });

    test('209 diagnostic distinguishes RTC permission from a live call', () async {
      final rtc = a.core.rtc;
      expect(rtc.directReady(b.id), true);
      expect(rtc.connected, false);
      expect(left.started || right.started, false);
      await call();
      expect(a.core.mobile.confirmedRecently(b.id), true);
      expect(a.core.mobile.canDiagnose(b.id), false);
      expect(await a.core.mobile.diagnoseAndRepair(b.id), 'd209Blocked');
      voiceA.say(71);
      await waitFor(() => voiceB.played.contains(71), 5000);
      a.core.hangUp();
      await waitFor(() => !rtc.owns(b.id));
      await rtc.configure(b.id, null);
      expect(rtc.directReady(b.id) || rtc.reserveReady(b.id), false);
    });

    test('214 194 re-enable calls without overriding relay lock or starting ICE', () async {
      final rtc = a.core.rtc;
      expect(rtc.options(b.id)?.direct, true);
      expect(rtc.canEnable(b.id), false);
      await rtc.configure(b.id, null);
      expect(rtc.canEnable(b.id), true);
      expect(rtc.options(b.id), isNull);
      await a.core.saveSettings({'relayOnly': true});
      await expectLater(rtc.enableDirect(b.id), throwsStateError);
      expect(rtc.options(b.id), isNull);
      await a.core.saveSettings({'relayOnly': false});
      await rtc.enableDirect(b.id);
      expect(rtc.options(b.id)?.direct, true);
      expect(left.started, false);
      expect(a.state.settings.readReceipts, true);
      await a.core.saveSettings({'readReceipts': false});
      expect(a.state.settings.readReceipts, false);
    });

    test('live position over authenticated SMP leaves no chat rows', () async {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final identity = a.state.contact(b.id)!.ik!,
          sender = b.state.contact(a.id)!.ik!;
      final count = (await b.core.db.msgs(a.id)).length;
      expect(
        await a.core.sharePosition(
          b.id,
          identity,
          timestamp: ts,
          point: (lat: 45.0, lon: 24.0, accuracy: 4),
          active: () => true,
        ),
        isTrue,
      );
      await waitFor(
        () =>
            b.state.livePositions.get(
              a.id,
              sender,
              DateTime.now().millisecondsSinceEpoch,
            ) !=
            null,
        5000,
      );
      expect(
        await a.core.sharePosition(
          b.id,
          identity,
          timestamp: ts + 1,
          active: () => true,
        ),
        isTrue,
      );
      await waitFor(
        () =>
            b.state.livePositions.get(
              a.id,
              sender,
              DateTime.now().millisecondsSinceEpoch,
            ) ==
            null,
        5000,
      );
      expect((await b.core.db.msgs(a.id)).length, count);
    });

    for (final (count, unavailable, history) in [
      (224, true, true),
      (290, true, true),
      (128, true, true),
      (128, false, false),
      (129, false, false),
      (129, true, false),
      (129, true, true),
    ]) {
      test(
        'incoming call with journal backlog $count unavailable=$unavailable deniedHistory=$history',
        () async {
          disk.denyRecovery = unavailable;
          disk.denyHistory = history;
          a.core.timing['smpReceiptCheck'] = 120000;
          b.mesh.emit('relayVisibility', {'background': true});
          disk.fail = true;
          for (int i = 0; i < count; i++) {
            await a.core.sendText(
              b.id,
              count == 290
                  ? 'held-$i${String.fromCharCodes(List.generate(960, (j) => 0x4e00 + ((i * 379 + j * 3671 + j * j) % 20000)))}'
                  : 'held-$i${history && (count == 128 || count == 224) ? '漢' * 960 : ''}',
            );
          }
          if (count == 290) {
            await waitFor(
              () =>
                  b.core.mobile.deliveryReport().contains('volatileInbox=290'),
              45000,
            );
          } else {
            await waitFor(() => disk.failures.toSet().length == count, 45000);
          }
          await b.core.queue;
          final n = y.frames.length;
          await a.core.startCall(b.id);
          await pause(4500);
          final rang = b.state.call?.status == 'ringing';
          a.core.hangUp();
          expect(y.frames.length, greaterThan(n));
          expect(rang, true);
        },
        timeout: const Timeout(Duration(seconds: 80)),
      );
    }

    test(
      'global relay privacy never falls back to direct calls or plain TURN',
      () async {
        final rtc = a.core.rtc;
        await rtc.configure(b.id, null);
        await a.core.saveSettings({'relayOnly': true});
        expect(rtc.options(b.id), isNull);
        expect(rtc.available(b.id), isFalse);
        await expectLater(
          rtc.configure(
            b.id,
            RtcOptions.turn('turn:relay.example:3478', 'client', 'test'),
          ),
          throwsFormatException,
        );
        await expectLater(
          rtc.configure(b.id, RtcOptions.turn('turns:relay.example:443', 'client', 'test')),
          throwsFormatException,
        );
        await a.core.saveSettings({'relayOnly': false});
        expect(rtc.options(b.id), isNull);
      },
    );

    test('208 upgrade preserves explicit direct permission without changing opt-outs', () async {
      await a.core.db.put('kv', 'rtcCalls/${a.id}/${b.id}', {'v': 1, 'mode': 'direct'});
      await a.core.close();
      cores.remove(a.core);
      final again = Core(mesh: a.mesh, raw: a.core.raw, notifier: (_) {},
          legacyRouteAdapters: false, mobileFactory: () async => x,
          torGateway: MailboxGateway(), rtcFactory: () => left);
      cores.add(again);
      await again.init();
      network(a, 'mobile', 3);
      await waitFor(() => again.mobile.available(b.id), 15000);
      expect(again.rtc.options(b.id)?.direct, true);
      await again.rtc.configure(b.id, null);
      expect(again.rtc.options(b.id), isNull);
    });

    for (final mode in [
      'invalid TURN',
      'opt-out',
      'TURN only',
      'handover off',
    ]) {
      test('restore keeps $mode private', () async {
        if (mode == 'invalid TURN') {
          await a.core.db.put('kv', 'rtcCalls/${a.id}/${b.id}', {
            'v': 1,
            'mode': 'turn',
            'server': 'turn.example:3478',
          });
        } else {
          final config = switch (mode) {
            'TURN only' => RtcOptions.turn(
              'turn.example:3478',
              'client',
              'test',
            ),
            'handover off' => RtcOptions.turn(
              'relay.example.org:443',
              'user',
              'test',
              wifiHandover: false,
            ),
            _ => null,
          };
          await a.core.db.put('kv', 'rtcCalls/${a.id}/${b.id}',
              config?.toStored() ?? {'v': 1, 'mode': 'off'});
        }
        await a.core.close();
        cores.remove(a.core);
        final again = Core(
          mesh: a.mesh,
          raw: a.core.raw,
          notifier: (_) {},
          mobileFactory: () async => x,
          torGateway: MailboxGateway(),
          rtcFactory: () => left,
        );
        cores.add(again);
        await again.init();
        network(a, 'mobile', 3);
        await waitFor(() => again.mobile.available(b.id), 15000);
        final restored = again.rtc.options(b.id);
        expect(restored, isNull);
        expect(again.rtc.available(b.id), isFalse);
        expect(left.started, isFalse);
      });
    }

    test(
      'paged cancellation queued offline across 101 items stays silent',
      () async {
        (y as _Paged).usePages = true;
        network(b, 'none', 3);
        await waitFor(() => !y.running);
        final start = y.frames.length;
        await a.core.startCall(b.id);
        await waitFor(() => y.frames.length == start + 1);
        a.core.hangUp();
        await waitFor(() => y.frames.length == start + 2);
        final marker = await a.core.sendText(b.id, 'still reachable');
        for (int i = 0; i < 98; i++) {
          await a.core.sendText(b.id, 'after-$i');
        }
        await waitFor(() => y.frames.length == start + 101, 10000);
        network(b, 'wifi', 4);
        await waitFor(() => marker.status == 'delivered', 6000);
        await b.core.queue;
        expect((b.mesh as _AlertMesh).alerts, isEmpty);
        expect(b.state.call, isNull);
        expect(right.started, isFalse);
        await call();
      },
    );

    for (final count in [8]) {
      test('audit151 consecutive offers $count', () async {
        (y as _Paged).usePages = true;
        network(b, 'none', 3);
        await waitFor(() => !y.running);
        final base = y.frames.length;
        for (var i = 0; i < count; i++) {
          await a.core.startCall(b.id);
          await waitFor(() => y.frames.length == base + 2 * i + 1);
          a.core.hangUp();
          await waitFor(() => y.frames.length == base + 2 * i + 2);
        }
        await a.core.startCall(b.id);
        await waitFor(() => y.frames.length == base + 2 * count + 1);
        network(b, 'wifi', 4);
        await waitFor(() => b.state.call?.status == 'ringing', 7500);
        expect(b.state.call?.status, 'ringing');
      });
    }
    for (final back in [6, 14]) {
      for (final cancel in [false, true]) {
        if (back > 6 && !cancel) continue;
        test('audit151 journal back=$back cancel=$cancel', () async {
          (y as _Paged).usePages = true;
          disk.denyHistory = disk.denyRecovery = disk.fail = true;
          a.core.timing['smpReceiptCheck'] = 120000;
          b.mesh.emit('relayVisibility', {'background': true});
          network(b, 'none', 3);
          await waitFor(() => !y.running);
          final base = y.frames.length;
          final sent = <Msg>[];
          for (int i = 0; i < 540; i++) {
            if (i == (cancel ? 499 : (540 - back))) {
              await waitFor(() => y.frames.length == base + i, 20000);
              await a.core.startCall(b.id);
              await waitFor(() => y.frames.length == base + i + 1);
            }
            if (cancel && i == (540 - back)) {
              a.core.hangUp();
              await waitFor(() => y.frames.length == base + i + 2);
            }
            sent.add(await a.core.sendText(b.id, 'held-$i'));
          }
          await waitFor(
            () => y.frames.length == base + 540 + (cancel ? 2 : 1),
            20000,
          );
          network(b, 'wifi', 4);
          await waitFor(() => disk.failures.length >= 400, 45000);
          await pause(2500);
          final alerts = (b.mesh as _AlertMesh).alerts
              .map((e) => e.$3)
              .toList();
          expect(sent.where((m) => m.status == 'delivered'), isEmpty);
          if (!cancel) a.core.hangUp();
          disk.denyHistory = disk.denyRecovery = disk.fail = false;
          await waitFor(
            () => sent.every((m) => m.status == 'delivered'),
            45000,
          );
          final ids = (await b.core.db.msgs(a.id))
              .where((r) => r['text']?.toString().startsWith('held-') == true)
              .map((r) => r['id']);
          expect(ids.toSet(), hasLength(540));
          expect(ids, hasLength(540));
          expect(alerts.contains('ringing'), !cancel);
        }, timeout: const Timeout(Duration(seconds: 120)));
      }
    }
    test('slow 1.8s SimpleX reads yield before the handoff deadline', () async {
      final e = _Paged()..delay = 1800;
      e.frames.addAll(List.generate(250, (i) => 'M1.$i'));
      final first = await e.packets(3, 0).timeout(const Duration(seconds: 5));
      expect(first.cursor, 0);
      final resumed = await e.packets(3, 0).timeout(const Duration(seconds: 5));
      expect(resumed.frames.first, '0');
      expect(resumed.cursor, greaterThan(0));
    });
    test('paged live offer survives a network switch between pages', () async {
      final paged = y as _Paged;
      paged.usePages = true;
      network(b, 'none', 3);
      await waitFor(() => !y.running);
      final start = y.frames.length;
      await a.core.startCall(b.id);
      await waitFor(() => y.frames.length == start + 1);
      for (int i = 0; i < 100; i++) {
        await a.core.sendText(b.id, 'pending-$i');
      }
      await waitFor(() => y.frames.length == start + 101, 10000);
      paged.onForward = () => network(b, 'mobile', 5);
      network(b, 'wifi', 4);
      await waitFor(() => b.state.call?.status == 'ringing', 12000);
      expect(paged.onForward, isNull);
      expect(
        (b.mesh as _AlertMesh).alerts.where((e) => e.$3 == 'ringing'),
        hasLength(1),
      );
      a.core.hangUp();
      await waitFor(() => b.state.call?.status != 'ringing', 8000);
    });

    test(
      'paged catch-up uses linear reads and returns ordered items',
      () async {
        final engine = _Paged();
        engine.frames.addAll(List.generate(5000, (i) => 'M1.$i'));
        var cursor = 0;
        final seen = <String>[];
        while (cursor < 5000) {
          final page = await engine.packets(3, cursor);
          expect(page.cursor, greaterThan(cursor));
          seen.addAll(page.frames);
          cursor = page.cursor;
        }
        expect(seen, List.generate(5000, (i) => '$i'));
        expect(engine.reads, lessThanOrEqualTo(101));
      },
    );

    test(
      'paged slow bootstrap resumes without skipping the oldest item',
      () async {
        final engine = _Paged()..delay = 120;
        engine.frames.addAll(List.generate(5000, (i) => 'M1.$i'));
        final first = await engine
            .packets(3, 0)
            .timeout(const Duration(seconds: 5));
        expect(first.cursor, 0);
        expect(first.frames, isEmpty);
        final reads = engine.reads;
        await pause(300);
        expect(engine.reads, reads);
        final resumed = await engine
            .packets(3, 0)
            .timeout(const Duration(seconds: 5));
        expect(resumed.frames.first, '0');
        expect(resumed.cursor, greaterThan(0));
        expect(engine.reads, lessThan(56));
      },
    );

    test(
      'queued SMP offer followed by its cancellation stays silent',
      () async {
        network(b, 'none', 3);
        await waitFor(() => !y.running);
        final start = y.frames.length;
        await a.core.startCall(b.id);
        await waitFor(() => y.frames.length == start + 1);
        a.core.hangUp();
        await waitFor(() => y.frames.length == start + 2);
        final marker = await a.core.sendText(b.id, 'still reachable');
        network(b, 'wifi', 4);
        await waitFor(() => marker.status == 'delivered', 6000);
        await b.core.queue;
        expect((b.mesh as _AlertMesh).alerts, isEmpty);
        expect(b.state.call, isNull);
        expect(right.started, isFalse);
        await call();
      },
    );

    test(
      'incoming call during a saturated journal preserves skipped messages',
      () async {
        disk.denyHistory = disk.denyRecovery = disk.fail = true;
        a.core.timing['smpReceiptCheck'] = 120000;
        b.mesh.emit('relayVisibility', {'background': true});
        final sent = <Msg>[];
        for (int i = 0; i < 422; i++) {
          final text = String.fromCharCodes(
            List.generate(
              960,
              (j) => 0x4e00 + ((i * 379 + j * 3671 + j * j) % 20000),
            ),
          );
          sent.add(await a.core.sendText(b.id, 'held-$i$text'));
        }
        await waitFor(() => disk.failures.length >= 400, 45000);
        await b.core.queue;
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing', 7500);
        expect(sent.where((m) => m.status == 'delivered'), isEmpty);
        a.core.hangUp();
        await waitFor(() => b.state.call?.status != 'ringing', 7500);
        expect(sent.where((m) => m.status == 'delivered'), isEmpty);
        disk.denyHistory = disk.denyRecovery = disk.fail = false;
        await waitFor(() => sent.every((m) => m.status == 'delivered'), 45000);
        final ids = (await b.core.db.msgs(a.id))
            .where((r) => r['text']?.toString().startsWith('held-') == true)
            .map((r) => r['id']);
        expect(ids, hasLength(422));
        expect(ids.toSet(), hasLength(422));
        expect(
          (b.mesh as _AlertMesh).alerts.where((e) => e.$3 == 'ringing'),
          hasLength(1),
        );
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    for (final compact in [true, false]) {
      test('paged priority when journal full compact=$compact', () async {
        (y as _Paged).usePages = true;
        disk.denyHistory = disk.denyRecovery = disk.fail = true;
        a.core.timing['smpReceiptCheck'] = 120000;
        b.mesh.emit('relayVisibility', {'background': true});
        final sent = <Msg>[];
        for (int i = 0; i < 540; i++) {
          final text = compact
              ? 'ok'
              : String.fromCharCodes(
                  List.generate(
                    960,
                    (j) => 0x4e00 + ((i * 379 + j * 3671 + j * j) % 20000),
                  ),
                );
          sent.add(await a.core.sendText(b.id, 'held-$i$text'));
        }
        await waitFor(() => disk.failures.length >= 400, 45000);
        await b.core.queue;
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing', 7500);
        expect(sent.where((m) => m.status == 'delivered'), isEmpty);
        a.core.hangUp();
        await waitFor(() => b.state.call?.status != 'ringing', 7500);
        expect(sent.where((m) => m.status == 'delivered'), isEmpty);
        disk.denyHistory = disk.denyRecovery = disk.fail = false;
        await waitFor(() => sent.every((m) => m.status == 'delivered'), 45000);
        final ids = (await b.core.db.msgs(a.id))
            .where((r) => r['text']?.toString().startsWith('held-') == true)
            .map((r) => r['id']);
        expect(ids, hasLength(540));
        expect(ids.toSet(), hasLength(540));
        expect(
          (b.mesh as _AlertMesh).alerts.where((e) => e.$3 == 'ringing'),
          hasLength(1),
        );
      }, timeout: const Timeout(Duration(seconds: 120)));
    }
    test(
      'a cancellation arriving before the SMP offer cannot start ringing',
      () async {
        network(b, 'none', 3);
        await waitFor(() => !y.running);
        final start = y.frames.length;
        await a.core.startCall(b.id);
        await waitFor(() => y.frames.length == start + 1);
        a.core.hangUp();
        await waitFor(() => y.frames.length == start + 2);
        final offer = y.frames.removeAt(start);
        y.frames.add(offer);
        final marker = await a.core.sendText(b.id, 'După închidere');
        network(b, 'wifi', 4);
        await waitFor(() => marker.status == 'delivered', 4000);
        expect(b.state.call, isNull);
        expect((b.mesh as _AlertMesh).alerts, isEmpty);
        expect(right.started, isFalse);
        await call();
        expect(b.state.call?.status, 'active');
      },
    );

    test(
      'a pending receipt survives receiver restart with the chat unopened',
      () async {
        y.failUpload = true;
        final m = await a.core.sendText(b.id, 'mesaj cu confirmare restantă');
        await waitFor(() => y.submissions.containsValue('sndError'));
        expect(m.status, isNot('delivered'));
        await b.core.close();
        cores.remove(b.core);
        y.failUpload = false;
        final after = Core(
          mesh: b.mesh,
          raw: b.core.raw,
          notifier: (_) {},
          mobileFactory: () async => y,
          torGateway: MailboxGateway(),
          rtcFactory: () => right,
        );
        cores.add(after);
        await after.init();
        network(b, 'wifi', 3);
        await waitFor(() => m.status == 'delivered', 5000);
        expect(
          after.state.chats.singleWhere((c) => c.id == a.id).unread,
          greaterThan(0),
        );
        expect(
          await after.db.keysByPrefix('kv', 'smpReceipts/${b.id}'),
          isEmpty,
        );
        expect(y.frames, hasLength(1));
      },
    );

    for (final video in [false, true]) {
      for (final incoming in [true, false]) {
        test(
          'RTC cannot bypass XFTP for media incoming=$incoming video=$video',
          () async {
            TestWidgetsFlutterBinding.ensureInitialized();
            final bridge = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            await a.core.saveSettings({'readReceipts': true});
            final commands = <MethodCall>[];
            final done = Completer<bool>();
            bridge.setMockMethodCallHandler(documentChannel, (command) async {
              commands.add(command);
              return done.future;
            });
            addTearDown(
              () => bridge.setMockMethodCallHandler(documentChannel, null),
            );
            final bytes = video
                ? await File('test/support/album_sample.mp4').readAsBytes()
                : fixturePng(64, 48);
            final tag = video ? '${"a" * 32}:1' : null;
            final name = video ? 'Messenger.mp4' : 'view.png';
            // No direct transfer should be staged.
            final docs = a.core.documents;
            if (incoming) {
              docs.receiveInternet(b.id, {
                't': 'rtcFile',
                'k': 'invite',
                'v': 1,
                'id': '1' * 32,
                'size': bytes.length,
                'name': name,
                'album': ?tag,
                if (video) 'albumVideo': true,
                'key': convert.base64.encode(Uint8List(32)),
                'photo': !video,
                'askRead': true,
                'ts': DateTime.now().millisecondsSinceEpoch,
              });
            } else {
              expect(
                docs.stage(
                  b.id,
                  name,
                  bytes.length,
                  'token',
                  photo: !video,
                  album: tag,
                ),
                false,
              );
            }
            expect(docs.current, isNull);
            expect(commands, isEmpty);
            expect(left.started || right.started, false);
          },
        );
      }
    }

    test('online documents cannot negotiate a direct file channel', () async {
      final sender = a.core.documents;
      expect(sender.preferInternet(b.id), isFalse);
      for (final size in [2000000001, 1048699]) {
        expect(sender.stage(b.id, 'document.pdf', size, 'token'), isFalse);
      }
      expect(sender.current, isNull);
      expect(b.core.documents.current, isNull);
      expect(left.started || right.started, false);
    });

    if (const bool.fromEnvironment('TEST_DIRECT_RTC')) {
      test(
        'direct 189 cannot bypass Tor even with a verified contact',
        () async {
          for (final (u, other) in [(a, b), (b, a)]) {
            u.state.contact(other.id)!.verification = 'qr';
            await expectLater(u.core.rtc.setChatAllowed(other.id, true), throwsStateError);
            expect(u.core.rtc.chatAllowed(other.id), false);
          }
          final msg = await a.core.sendText(b.id, 'online');
          await waitFor(() => !a.state.outbox.containsKey(msg.id), 15000);
          expect(msg['deliveryRoute'], isNot('p2p'));
          expect(msg['deliveredViaTor'], true);
          expect(left.started || right.started, false);
          expect(b.state.msgs(a.id)!.where((m) => m.text == 'online'), hasLength(1));
        },
        timeout: const Timeout(Duration(seconds: 70)),
      );
      test('direct 189 refusing IP disclosure never starts ICE', () async {
        b.core.rtc.approveDirectCall = (_) async => false;
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        await b.core.acceptCall();
        expect(left.started || right.started, isFalse);
      });
    }
    test('217 answer receipt survives the ringing deadline during SDP gathering', () async {
      final gate = Completer<void>();
      right.gathering = gate;
      try {
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final accepting = b.core.acceptCall();
        await waitFor(() => a.state.call?['remoteAnswer216'] == true, 5000);
        await pause(8300);
        expect(a.core.calls.ringRemaining, 0);
        expect(a.state.call?.status, 'ringing');
        expect(a.state.call?['remoteAnswer216'], isTrue);
        gate.complete();
        await accepting;
        await waitFor(() => a.state.call?.status == 'active' &&
            b.state.call?.status == 'active', 6000);
        a.core.hangUp();
      } finally {
        if (!gate.isCompleted) gate.complete();
      }
    }, timeout: const Timeout(Duration(seconds: 45)));

    test('235 retry lost acceptance receipt during ICE without ringing again', () async {
      final gate = Completer<void>();
      right.gathering = gate;
      var receipts = 0;
      b.mesh.sealHook = (tag, bytes) async {
        final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
        if (msg['k'] == 'answering216' && ++receipts == 1) {
          throw StateError('receipt failed before submission');
        }
        return b.mesh.sig.signalSeal(tag, bytes);
      };
      try {
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final accepting = b.core.acceptCall();
        await waitFor(() => a.state.call?['remoteAnswer216'] == true, 5000);
        expect(receipts, 2);
        expect(b.core.rtc.torReport?['answerReceiptAttempts'], 2);
        await waitFor(() => b.core.rtc.torReport?['answerReceiptSubmitted'] == true);
        expect((b.mesh as _AlertMesh).alerts.where((e) => e.$3 == 'ringing'),
            hasLength(1));
        gate.complete();
        await accepting;
        await waitFor(() => a.state.call?.status == 'active' &&
            b.state.call?.status == 'active', 6000);
        expect(b.core.rtc.torReport?['rtcStartAttempts'], 1);
        expect(b.core.rtc.torReport?['rtcStartMs'], isA<int>());
        expect(b.core.rtc.torReport?['rtcSignalMs'], isA<int>());
        a.core.hangUp();
      } finally {
        if (!gate.isCompleted) gate.complete();
      }
    });

    test('216 simultaneous taps prompt once and establish one call', () async {
      final consent = Completer<bool>();
      var prompts = 0;
      b.core.rtc.approveDirectCall = (_) {
        prompts++;
        return consent.future;
      };
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      final first = b.core.acceptCall();
      final second = b.core.acceptCall();
      consent.complete(true);
      await Future.wait([first, second]);
      await waitFor(() => a.state.call?.status == 'active' &&
          b.state.call?.status == 'active', 6000);
      expect(prompts, 1);
      expect((b.mesh as _AlertMesh).alerts.where((e) => e.$3 == 'ringing'),
          hasLength(1));
      a.core.hangUp();
    });

    test('216 locked hidden chat cannot launch media from the notification', () async {
      b.core.chatOf(a.id)!['vaultHidden'] = true;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      b.state.lockedCall = true;
      try {
        await b.core.acceptCall();
        expect(right.started, isFalse);
        expect(b.state.call?.status, isNot('active'));
      } finally {
        b.state.lockedCall = false;
        a.core.hangUp();
      }
    });

    test('encrypted audio and video in both directions on SimpleX', () async {
      network(b, 'wifi', 3);
      await waitFor(
        () =>
            b.core.internet.path == InternetPath.wifi &&
            b.core.rtc.available(a.id),
        15000,
      );
      expect(a.core.internet.path, InternetPath.mobile);
      expect(a.core.callAccess(b.id)?.simplex, SimplexCallStatus.ready);
      expect(b.core.callAccess(a.id)?.simplex, SimplexCallStatus.ready);
      await call();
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
      for (final (u, dir) in [(a, 'out'), (b, 'in')]) {
        final id = u.state.msgs(u == a ? b.id : a.id)!.last.id;
        await u.core.db.waitForMessage(id);
        final record =
            (await u.core.db.recentCalls()).single['callRecord'] as Map;
        expect(record['dir'], dir);
        expect(record['video'], true);
        expect(record['reason'], 'ended');
      }
    });
    test('adaptive WebRTC reaches 720p and 48 kbps both ways', () async {
      network(b, 'wifi', 3);
      await waitFor(
        () =>
            b.core.internet.path == InternetPath.wifi &&
            b.core.rtc.available(a.id),
        15000,
      );
      await call();
      final timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        voiceA.say(7);
        voiceB.say(8);
      });
      try {
        a.core.calls.video!.toggle();
        b.core.calls.video!.toggle();
        await waitFor(
          () =>
              cameraA.quality == 3 &&
              cameraB.quality == 3 &&
              a.core.calls.video!.remote.value?.length == _hdFrame.length &&
              b.core.calls.video!.remote.value?.length == _hdFrame.length,
          16000,
        );
        for (final u in [a, b]) {
          expect(u.state.call!['audioRate'], 48000);
          expect(u.state.call!['relayRttMs'], greaterThan(0));
          expect(u.core.calls.video!.hd, true);
          expect(u.core.calls.video!.receivedFps, greaterThan(0));
          expect(u.core.calls.video!.sentFps, greaterThan(0));
        }
        expect(voiceA.played, contains(8));
        expect(voiceB.played, contains(7));
        expect(a.core.calls.video!.remote.value, _hdFrame);
        expect(b.core.calls.video!.remote.value, _hdFrame);
        expect(cameraA.quality, 3);
        expect(cameraA.starts, 1);
        expect(cameraB.quality, 3);
        timer.cancel();
        a.core.hangUp();
        await waitFor(() => b.state.call?.status == 'ended');
      } finally {
        timer.cancel();
      }
    });
    test(
      'distinguish paired chat, consent, cellular validation and offline',
      () async {
        await a.core.rtc.configure(b.id, null);
        expect(a.core.mobile.paired(b.id), true);
        expect(a.core.rtc.options(b.id), isNull);
        final stored = await a.core.db.get('kv', 'rtcCalls/${a.id}/${b.id}');
        expect(stored, {'v': 1, 'mode': 'off'});
        expect(a.core.callAccess(b.id)?.simplex, SimplexCallStatus.disabled);
        expect(a.core.callAccess(b.id)?.ready, false);
        await a.core.rtc.configure(b.id, const RtcOptions.direct());
        expect(a.core.rtc.options(b.id)?.direct, true);
        expect(await a.core.db.get('kv', 'rtcCalls/${a.id}/${b.id}'), isNull);
        a.mesh.emit('networkRoute', {
          'kind': 'mobile',
          'generation': 3,
          'validated': false,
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
      },
    );
    int alerts() => (b.mesh as _AlertMesh).alerts
        .where((entry) => entry.$3 == 'ringing')
        .length;

    void newLinks() {
      left = _LoopRtc();
      right = _LoopRtc();
      left.other = right;
      right.other = left;
    }

    Future<void> speak(int n) async {
      voiceA.say(n);
      voiceB.say(n + 1);
      await waitFor(
        () => voiceA.played.contains(n + 1) && voiceB.played.contains(n),
        5000,
      );
    }

    Future<void> localStart() async {
      for (final (u, other) in [(a, b), (b, a)]) {
        network(u, 'wifi', 3);
        u.mesh.offline = false;
        expect(u.core.rtc.options(other.id)?.wifiHandover, false);
      }
      connect(a.mesh, b.mesh);
      await waitFor(
        () =>
            a.core.neighborOf(b.id, null) != null &&
            b.core.neighborOf(a.id, null) != null &&
            a.core.rtc.available(b.id) &&
            b.core.rtc.available(a.id),
        15000,
      );
      await call();
      expect(a.state.call!['internetPath'], isNull);
      expect(left.started || right.started, false);
      await speak(60);
    }

    void loseWifi(User u, User other) {
      u.mesh.offline = true;
      u.mesh.neighbors.clear();
      u.core.onNeighbor({
        'node': other.mesh.node,
        'medium': 'lan',
        'up': false,
        'kbps': 0,
      });
    }

    for (final redact in [true, false]) {
      test('vault incoming name redact=$redact', () async {
        b.core.chatOf(a.id)!['vaultHidden'] = true;
        await b.core.saveSettings({'privateAlerts': redact});
        expect(b.state.hidesChat(a.id), true);
        b.mesh.emit('relayVisibility', {'background': true});
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final name = (b.mesh as _AlertMesh).alerts
            .firstWhere((e) => e.$3 == 'ringing')
            .$4;
        expect(name, isNull);
        a.core.hangUp();
      });
    }
    test(
      'handover after opening a remote end stops ringing even offline',
      () async {
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final mesh = b.mesh as _AlertMesh;
        mesh.afterEndOpened = () async {
          network(b, 'none', 3);
          await waitFor(() => !y.running);
        };
        a.core.hangUp();
        await waitFor(() => !y.running, 3000);
        await b.core.queue;
        await waitFor(() => b.state.call?.status == 'ended', 1500);
        expect(mesh.afterEndOpened, isNull);
        expect(alerts(), 1);
        expect(right.started, isFalse);
        expect(b.core.rtc.owns(a.id), isFalse);
      },
    );

    test(
      'handover during accept waits for the validated route without ringing again',
      () async {
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final id = b.state.call!.id;
        network(b, 'none', 3);
        await waitFor(() => !y.running);
        final accepting = b.core.acceptCall();
        await waitFor(() => b.state.call?.status == 'connecting');
        expect(right.started, isFalse);
        network(b, 'wifi', 4);
        await waitFor(
          () =>
              a.state.call?.status == 'active' &&
              b.state.call?.status == 'active',
          3500,
        );
        await accepting;
        expect(b.state.call?.id, id);
        expect(alerts(), 1);
        await speak(34);
        a.core.hangUp();
      },
    );

    test(
      'handover discards stale SDP if Wi-Fi changes while gathering',
      () async {
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final old = right..gathering = Completer<void>();
        final accepting = b.core.acceptCall();
        await waitFor(() => old.started);
        network(b, 'wifi', 3);
        await waitFor(
          () =>
              b.core.internet.path == InternetPath.wifi &&
              b.core.rtc.available(a.id),
        );
        newLinks();
        old.gathering!.complete();
        await waitFor(
          () =>
              a.state.call?.status == 'active' &&
              b.state.call?.status == 'active',
          4000,
        );
        await accepting;
        expect(old.closed, isTrue);
        expect(right.opened, isTrue);
        expect(alerts(), 1);
        await speak(18);
        a.core.hangUp();
      },
    );

    test(
      '235 terminal ICE callback during route change regathers only once',
      () async {
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final old = right..gathering = Completer<void>();
        final accepting = b.core.acceptCall();
        await waitFor(() => old.started);
        network(b, 'wifi', 3);
        await waitFor(
          () =>
              b.core.internet.path == InternetPath.wifi &&
              b.core.rtc.available(a.id),
        );
        newLinks();
        old.connection(false);
        old.connection(false);
        old.gathering!.complete();
        await waitFor(
          () =>
              a.state.call?.status == 'active' &&
              b.state.call?.status == 'active',
          4000,
        );
        await accepting;
        expect(old.closed, isTrue);
        expect(right.opened, isTrue);
        expect(b.core.rtc.torReport?['rtcRegathers'], 1);
        expect(b.core.rtc.torReport?['rtcStartAttempts'], 2);
        expect(b.core.rtc.torReport?['rtcFailureStage'], isNull);
        expect(alerts(), 1);
        await speak(18);
        a.core.hangUp();
      },
    );

    for (final kind in ['mobile', 'wifi']) {
      test('local Wi-Fi loss on $kind cannot authorize IP disclosure', () async {
        await localStart();
        expect(a.core.calls.wifiRole(b.id, a.state.call!.id!), isNull);
        expect(b.core.calls.wifiRole(a.id, b.state.call!.id!), isNull);
        for (final (u, v) in [(a,b),(b,a)]) {
          loseWifi(u, v);
          network(u, kind, 4);
        }
        await Future<void>.delayed(const Duration(seconds: 4));
        expect(left.started || right.started, false);
        expect(a.core.rtc.connected || b.core.rtc.connected, false);
      });
    }

    test('local Wi-Fi brief interruption keeps the local call', () async {
      await localStart();
      final id = a.state.call!.id;
      loseWifi(a, b);
      loseWifi(b, a);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      a.mesh.offline = b.mesh.offline = false;
      connect(a.mesh, b.mesh);
      await waitFor(
        () =>
            a.core.neighborOf(b.id, null) != null &&
            b.core.neighborOf(a.id, null) != null,
      );
      await speak(36);
      expect(a.state.call!.id, id);
      expect(a.state.call!['repairRtc'], isNot(true));
      expect(left.started || right.started, false);
    });

    test('local hangup after Wi-Fi loss never opens ICE', () async {
      await localStart();
      loseWifi(a, b);
      loseWifi(b, a);
      a.core.hangUp();
      await waitFor(() => a.state.call?.status == 'ended', 3000);
      expect(left.started || right.started, false);
    });

    test(
      'caller video survives delayed media after Wi-Fi to cellular handover',
      () async {
        network(a, 'wifi', 3);
        await waitFor(
          () =>
              a.core.internet.path == InternetPath.wifi &&
              a.core.rtc.available(b.id),
          15000,
        );
        await call();
        await speak(20);
        final id = a.state.call!.id;
        a.core.calls.video!.toggle();
        b.core.calls.video!.toggle();
        await waitFor(
          () =>
              a.core.calls.video!.remote.value != null &&
              b.core.calls.video!.remote.value != null,
        );
        final old = left;
        newLinks();
        left.dropFrames = right.dropFrames = true;
        network(a, 'none', 4);
        await waitFor(() => a.core.internet.path == InternetPath.none);
        old.connection(false);
        await pause(15500);
        network(a, 'mobile', 5);
        await waitFor(
          () =>
              left.started &&
              right.started &&
              a.core.rtc.connected &&
              b.core.rtc.connected,
          10000,
        );
        // ICE is up, but neither side has received authenticated media yet.
        await pause(1250);
        expect(a.state.call?.id, id);
        expect(a.state.call?['repairRtc'], true);
        expect(b.state.call?.id, id);
        left.dropFrames = right.dropFrames = false;
        await speak(33);
        expect(a.state.call!['cameraOn'], true);
        expect(b.state.call!['cameraOn'], true);
        await waitFor(
          () =>
              a.core.calls.video!.remote.value != null &&
              b.core.calls.video!.remote.value != null,
          5000,
        );
        expect(a.state.call!['reconnecting'], false);
        expect(b.state.call!['reconnecting'], false);
        expect(alerts(), 1);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'live handover restores encrypted audio and video in the same call',
      () async {
        network(b, 'wifi', 3);
        await waitFor(
          () =>
              b.core.internet.path == InternetPath.wifi &&
              b.core.rtc.available(a.id),
          15000,
        );
        await call();
        await speak(20);
        final id = a.state.call!.id;
        final since = a.state.call!.startedAt;
        final previous = left, other = right;
        a.core.calls.video!.toggle();
        b.core.calls.video!.toggle();
        await waitFor(
          () =>
              a.core.calls.video!.remote.value != null &&
              b.core.calls.video!.remote.value != null,
        );
        newLinks();
        network(b, 'mobile', 4);
        other.connection(false);
        expect(b.state.call!['repairRtc'], true);
        await waitFor(
          () =>
              left.started &&
              right.started &&
              a.core.rtc.connected &&
              b.core.rtc.connected,
          20000,
        );
        expect(previous.closed && other.closed, true);
        // A stale event from either retired channel must not close the new one.
        previous.connection(false);
        other.connection(false);
        expect(a.core.rtc.connected && b.core.rtc.connected, true);
        await speak(30);
        await waitFor(
          () =>
              a.core.calls.video!.remote.value != null &&
              b.core.calls.video!.remote.value != null &&
              left.sent.any((p) => p.first == 4) &&
              right.sent.any((p) => p.first == 4),
          5000,
        );
        expect(a.state.call!.id, id);
        expect(b.state.call!.id, id);
        expect(a.state.call!.startedAt, since);
        expect(a.state.call!['reconnecting'], false);
        expect(b.state.call!['repairRtc'], false);
        expect(cameraA.starts, 1);
        expect(cameraB.starts, 1);
        expect(alerts(), 1);
        a.core.hangUp();
        await waitFor(() => b.state.call?.status == 'ended');
      },
    );

    test(
      'both links can fail together without changing direct consent or mute',
      () async {
        const cfg = RtcOptions.direct();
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
        await waitFor(
          () =>
              left.started &&
              right.started &&
              a.core.rtc.connected &&
              b.core.rtc.connected,
          6000,
        );
        expect(left.options, same(cfg));
        expect(right.options, same(cfg));
        expect(a.state.call!.muted, true);
        expect(a.state.call!.id, id);
        expect(alerts(), 1);
        expect(a.state.call!['repairRtc'], true);
        voiceB.say(40);
        await waitFor(() => voiceA.played.contains(40));
        expect(a.state.call!['repairRtc'], false);
      },
    );

    test(
      'caller requests repair after offline interval and camera stays off',
      () async {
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
        await waitFor(
          () =>
              left.started &&
              right.started &&
              a.core.rtc.connected &&
              b.core.rtc.connected,
          6000,
        );
        await speak(33);
        expect(a.state.call!['cameraOn'], false);
        expect(cameraA.starts, 1);
        expect(cameraA.stops, 1);
        expect(alerts(), 1);
      },
    );

    test(
      'twenty consecutive bidirectional media recoveries keep a single call',
      () async {
        await call();
        await speak(9);
        final id = a.state.call!.id;
        a.core.calls.video!.toggle();
        b.core.calls.video!.toggle();
        await waitFor(
          () =>
              a.core.calls.video!.remote.value != null &&
              b.core.calls.video!.remote.value != null,
        );
        final durations = <int>[];
        for (var i = 0; i < 20; i++) {
          final oldLeft = left, oldRight = right;
          newLinks();
          final clock = Stopwatch()..start();
          if (i % 3 != 1) network(a, i.isEven ? 'wifi' : 'mobile', i + 3);
          if (i % 3 != 0) network(b, i.isEven ? 'mobile' : 'wifi', i + 3);
          if (i % 3 != 1) oldLeft.connection(false);
          if (i % 3 != 0) oldRight.connection(false);
          await waitFor(
            () =>
                left.opened &&
                right.opened &&
                a.core.rtc.connected &&
                b.core.rtc.connected,
            16000,
          );
          expect(oldLeft.closed && oldRight.closed, isTrue);
          await speak(100 + i * 2);
          await waitFor(
            () =>
                left.sent.any((p) => p.first == 4) &&
                right.sent.any((p) => p.first == 4),
            5500,
          );
          durations.add(clock.elapsedMilliseconds);
          expect(a.state.call!.id, id);
          expect(b.state.call!.id, id);
          expect(alerts(), 1);
        }
        expect(cameraA.starts, 1);
        expect(cameraB.starts, 1);
        debugPrint('RTC simulated repair until media ms=$durations');
        a.core.hangUp();
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    for (final bounce in [false, true]) {
      test(
        'rapid handover retries a ${bounce ? "stale" : "failed"} ICE repair',
        () async {
          await call();
          await speak(20);
          final id = a.state.call!.id;
          if (bounce) {
            a.core.calls.video!.toggle();
            b.core.calls.video!.toggle();
            await waitFor(
              () =>
                  a.core.calls.video!.remote.value != null &&
                  b.core.calls.video!.remote.value != null,
            );
          }
          final old = right;
          newLinks();
          final pending = right;
          pending.reject = !bounce;
          pending.stall = bounce;
          network(b, 'wifi', 3);
          old.connection(false);
          await waitFor(() => bounce ? left.started : pending.closed, 5000);
          if (bounce) {
            await pause(250);
            expect(pending.opened, isFalse);
          }
          newLinks();
          final clock = Stopwatch()..start();
          if (bounce) network(b, 'mobile', 4);
          await waitFor(() => left.opened && right.opened, 6500);
          expect(pending.closed, isTrue);
          if (bounce) pending.connection(false);
          await speak(31);
          if (bounce) {
            await waitFor(
              () =>
                  left.sent.any((p) => p.first == 4) &&
                  right.sent.any((p) => p.first == 4),
              5000,
            );
            expect(cameraA.starts, 1);
            expect(cameraB.starts, 1);
          }
          debugPrint(
            'repair bounce=$bounce mediaMs=${clock.elapsedMilliseconds}',
          );
          expect(a.state.call!.id, id);
          expect(b.state.call!.id, id);
          expect(a.state.call!['repairRtc'], isFalse);
          expect(b.state.call!['repairRtc'], isFalse);
          expect(alerts(), 1);
          a.core.hangUp();
        },
      );
    }

    test(
      'rapid handover on the caller retires an unanswered mobile link',
      () async {
        network(a, 'wifi', 3);
        await waitFor(
          () =>
              a.core.internet.path == InternetPath.wifi &&
              a.core.rtc.available(b.id),
        );
        await call();
        await speak(9);
        final id = a.state.call!.id;
        final old = left;
        newLinks();
        final stale = left;
        right.stall = true;
        network(a, 'mobile', 4);
        old.connection(false);
        await waitFor(() => stale.started, 5000);
        await pause(250);
        expect(stale.opened, isFalse);
        newLinks();
        final clock = Stopwatch()..start();
        network(a, 'wifi', 5);
        await waitFor(() => left.opened && right.opened, 6500);
        expect(stale.closed, isTrue);
        stale.connection(false);
        await speak(42);
        debugPrint('caller bounce mediaMs=${clock.elapsedMilliseconds}');
        expect(a.state.call!.id, id);
        expect(b.state.call!.id, id);
        expect(alerts(), 1);
        a.core.hangUp();
      },
    );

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

    test(
      'silent channel after switching networks triggers one repair',
      () async {
        await call();
        await speak(70);
        newLinks();
        network(a, 'wifi', 3);
        await waitFor(
          () =>
              left.started &&
              right.started &&
              a.core.rtc.connected &&
              b.core.rtc.connected,
          7500,
        );
        await speak(72);
        expect(alerts(), 1);
        expect(a.state.call?['repairRtc'], false);
      },
    );

    test(
      'hangup during repair cancels late responses and does not ring',
      () async {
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
      },
    );

    test('208 failed first accept enqueue recovers without ringing twice', () async {
      var accepts = 0;
      b.mesh.sealHook = (tag, bytes) async {
        final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
        if (msg['k'] == 'accept' && ++accepts == 1) {
          throw StateError('failed before submit');
        }
        return b.mesh.sig.signalSeal(tag, bytes);
      };
      await call();
      expect(accepts, 2);
      expect(alerts(), 1);
      expect(a.state.call!.id, b.state.call!.id);
      a.core.hangUp();
    });

    test('a legacy peer retains the original link failure behavior', () async {
      b.mesh.sealHook = (tag, bytes) {
        final msg = convert.jsonDecode(convert.utf8.decode(bytes)) as Map;
        msg.remove('resume');
        return b.mesh.sig.signalSeal(
          tag,
          Uint8List.fromList(convert.utf8.encode(convert.jsonEncode(msg))),
        );
      };
      await call();
      left.connection(false);
      expect(a.state.call?.reason, 'lost');
      expect(a.core.rtc.owns(b.id), false);
      expect(alerts(), 1);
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
    for (final wifi in [false, true]) {
      test(
        'initial ICE loss retries once after acceptance on mobile to ${wifi ? 'Wi-Fi' : 'mobile'}',
        () async {
          if (wifi) {
            network(b, 'wifi', 3);
            await waitFor(
              () =>
                  b.core.internet.path == InternetPath.wifi &&
                  b.core.rtc.available(a.id),
              15000,
            );
          }
          right.stall = true;
          final first = left, second = right;
          await a.core.startCall(b.id);
          await waitFor(() => b.state.call?.status == 'ringing');
          final id = a.state.call!.id;
          final connected = b.core.acceptCall();
          await waitFor(
            () =>
                first.started &&
                second.started &&
                a.state.call?.status == 'connecting',
          );
          await pause(120);
          newLinks();
          if (wifi) {
            first.connection(false);
          } else {
            second.connection(false);
          }
          await waitFor(() => right.opened && left.opened, 10000);
          await connected;
          expect(first.closed && second.closed, true);
          expect(a.state.call!.id, id);
          expect(b.state.call!.id, id);
          expect(a.state.call!.status, 'active');
          expect(b.state.call!.status, 'active');
          expect(alerts(), 1);
          expect(left.options!.direct, true);
          expect(left.options!.relayOnly, false);
          second.connection(false);
          await speak(9);
          a.core.hangUp();
        },
      );
    }
    test(
      'Wi-Fi lost during ICE after acceptance waits for cellular validation',
      () async {
        network(a, 'wifi', 3);
        await waitFor(
          () =>
              a.core.internet.path == InternetPath.wifi &&
              a.core.rtc.available(b.id),
        );
        right.stall = true;
        final first = left, second = right;
        await a.core.startCall(b.id);
        await waitFor(() => b.state.call?.status == 'ringing');
        final id = a.state.call!.id;
        final connected = b.core.acceptCall();
        await waitFor(
          () =>
              first.started &&
              second.started &&
              a.state.call?.status == 'connecting',
        );
        await pause(120);
        network(a, 'none', 4);
        await waitFor(() => a.core.internet.path == InternetPath.none);
        newLinks();
        first.connection(false);
        await pause(650);
        expect(a.state.call!.status, 'connecting');
        expect(left.started, false);
        network(a, 'mobile', 5);
        await waitFor(() => right.opened && left.opened, 10000);
        await connected;
        expect(a.state.call!.id, id);
        expect(b.state.call!.id, id);
        expect(a.state.call!.status, 'active');
        expect(b.state.call!.status, 'active');
        await speak(12);
        a.core.hangUp();
      },
    );

    test('lost initial ICE repair request survives a network switch', () async {
      right.stall = true;
      final first = left, second = right;
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      final id = a.state.call!.id;
      final connected = b.core.acceptCall();
      await waitFor(
        () =>
            first.started &&
            second.started &&
            a.state.call?.status == 'connecting',
      );
      await pause(250);
      newLinks();
      final before = x.submissions.length;
      x.hold = true;
      first.connection(false);
      await waitFor(() => x.submissions.length > before);
      x.hold = false;
      network(a, 'wifi', 7);
      await waitFor(() => left.opened && right.opened, 6500);
      await connected;
      expect(a.state.call!.id, id);
      expect(b.state.call!.id, id);
      expect(alerts(), 1);
      expect(first.closed && second.closed, true);
      a.core.hangUp();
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
}

class _Paged extends Mailbox implements SimplexTransport {
  late final chat = SimplexChat(this);
  int reads = 0;
  void Function()? onForward;
  int delay = 0;
  bool usePages = true;
  @override
  Future<Map> command(String cmd) async {
    reads++;
    if (delay > 0) await pause(delay);
    final before = RegExp('before=([0-9]+)').firstMatch(cmd);
    final after = RegExp('after=([0-9]+)').firstMatch(cmd);
    if (after != null && onForward != null) {
      final switchRoute = onForward;
      onForward = null;
      switchRoute!();
      await pause(120);
    }
    final start = after == null ? null : int.parse(after[1]!);
    final end = start != null && start + 100 < frames.length
        ? start + 100
        : before == null
        ? frames.length
        : int.parse(before[1]!) - 1;
    return {
      'result': {
        'type': 'apiChat',
        'chat': {
          'chatItems': [
            for (int i = start ?? (end > 100 ? end - 100 : 0); i < end; i++)
              {
                'meta': {'itemId': i + 1},
                'content': {
                  'type': 'rcvMsgContent',
                  'msgContent': {'type': 'text', 'text': frames[i]},
                },
              },
          ],
        },
      },
    };
  }

  @override
  Future<({int cursor, List<String> frames})> packets(int id, int after) =>
      usePages ? chat.packets(id, after) : super.packets(id, after);
}
