import 'package:ripplo/simplex/tor.dart';
import 'package:ripplo/util/qr_multipart_codec.dart';
import 'dart:async' show Completer, StreamController, StreamSubscription, unawaited;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show SignalPreKeys;
import 'package:ripplo/core/direct_document.dart' show documentChannel;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/core/app_state.dart' show Msg, SecurityProfile;
import 'package:ripplo/crypto/contact_card_codec.dart';
import 'package:ripplo/util/js_compat.dart' as clock;
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/transport_policy.dart';
import 'package:ripplo/simplex/overlay_sdk_routing.dart';
import 'support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart'
    show hex, random, b64url, unb64url;
import 'package:crypto/crypto.dart' as digest;

import 'core_msgs_test.dart' hide main, waitFor;
import 'core_msgs_test.dart' as fixture show waitFor;
import 'internet_routes_test.dart' show StableMesh;

// Only the explicitly isolated public-overlay experiment gets the wider
// latency budget. The normal regression suite retains its exact thresholds.
final _liveOverlayFixture = Platform.environment['LIVE_OVERLAY_LAB'] == '1';
bool get _mixedOverlayFixture => Platform.environment['MESSENGER_LAB_PROXY_CONTRACT'] == 'mixed';
PrivateTransport _fixtureRoute({bool second = false}) {
  if (_mixedOverlayFixture) {
    final swapped = Platform.environment['MESSENGER_LAB_SWAP'] == '1';
    return second != swapped ? PrivateTransport.lokinet : PrivateTransport.veilid;
  }
  return Platform.environment['MESSENGER_LAB_PROXY_CONTRACT'] == 'veilid'
      ? PrivateTransport.veilid : PrivateTransport.lokinet;
}
Future<T> waitFor<T extends Object>(T? Function() fn, [int ms = 15000]) =>
    fixture.waitFor(fn, _liveOverlayFixture ? ms * 4 : ms);

const localPolicy = (
  id: 1,
  text: 'local test',
  providers: 'localhost',
  requiredIds: <int>[],
);

class _SnapshotMesh extends StableMesh {
  int snapshots = 0;
  @override
  Future<List<Map<String, Object?>>> getNeighbors() async {
    snapshots++;
    return [
      for (final node in neighbors)
        {'node': node, 'medium': 'lan', 'kbps': 1000},
    ];
  }
}

class _SwitchingMesh extends StableMesh {
  Future<void> Function()? afterOpen;

  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) async {
    final result = await super.signalOpen(payload);
    final hook = afterOpen;
    afterOpen = null;
    await hook?.call();
    return result;
  }
}

class _SlowReview extends Mailbox {
  final blocked = Completer<String>();
  @override
  Future<String> submission(int contact, int item) =>
      item == 1 ? blocked.future : super.submission(contact, item);
}

class _Unavailable extends Mailbox {
  bool fail = false;
  int attempts = 0;
  @override
  Future<void> reconnect() async {
    attempts++;
    if (fail) throw const SxException('sxRequestFailed');
    await super.reconnect();
  }
}

class MailboxGateway implements TorGateway {
  bool online = true;
  @override
  Future<int?> poll() async => online ? 9150 : null;
  @override
  Future<void> stop() async {}
}

class Mailbox implements SimplexChat {
  int? proxy;
  @override
  Future<void> configureProxy(int? port) async {
    if (port == null) throw StateError('Tor required');
    proxy = port;
  }
  // A local, in-memory queue has no public operator. Keep high-volume
  // receiver journal tests independent of the public SMP sender limit.
  @override
  int? pendingLimit;
  @override
  String? get operatorTerms => null;
  late Mailbox other;
  @override
  Stream<void>? activity;
  StreamController<void>? notifications;
  int drainCount = 0;
  final frames = <String>[];
  bool linked = false;
  final networks = <String>[];
  final submissions = <int, String>{};
  bool failUpload = false;
  final joins = <int>[];
  int rejectConfirmations = 0;
  int confirmationAttempts = 0;
  bool stalled = false, reject = false, hold = false, slow = false;
  @override
  Future<bool?> subscription(int id, int connection) async => null;
  int reconnects = 0;
  int stopDelay = 0;
  @override
  Future<void> network(String transport, {required bool online}) async {
    networks.add('$transport/$online');
  }

  @override
  Future<void> reconnect() async {
    reconnects++;
  }

  @override
  Future<String> submission(int contact, int item) async => submissions[item]!;
  @override
  bool running = false;
  @override
  String? name;
  @override
  Future<SxPolicy> prepare() async => localPolicy;
  @override
  Future<void> accept(SxPolicy policy) async {}
  @override
  Future<void> create(String alias) async {
    name = alias;
  }

  @override
  Future<void> start() async {
    running = true;
  }

  @override
  Future<void> stop() async {
    if (stopDelay > 0) await pause(stopDelay);
    running = false;
  }

  @override
  Future<bool> changed() async {
    drainCount++;
    return true;
  }

  @override
  Future<List<String>> relayHosts() async => [];
  @override
  Future<({int connection, String link})> invite({String? host}) async =>
      (connection: 1, link: 'simplex:/invitation#test');
  @override
  Future<int> join(String link, {String? host}) async {
    other.linked = linked = true;
    return 1;
  }

  @override
  Future<List<SxContact>> contacts() async => [
    if (linked)
      (id: 3, connection: 1, latest: frames.length, name: '', unread: 0),
  ];
  @override
  Future<({int cursor, List<String> frames})> packets(
    int id,
    int after,
  ) async => (
    cursor: frames.length,
    frames: [
      for (final f in frames.skip(after))
        f.startsWith('M1.') ? f.substring(3) : f,
    ],
  );
  @override
  Future<int> send(int id, String text) async {
    if (!running || id != 3 || !RegExp(r'^(M1|J1|A1|J2|A2)\.').hasMatch(text)) {
      throw StateError('bad packet');
    }
    if (text.startsWith('J1.') || text.startsWith('J2.')) {
      joins.add(clock.now());
    }
    if (text.startsWith('A1.') || text.startsWith('A2.')) {
      confirmationAttempts++;
      if (confirmationAttempts <= rejectConfirmations) {
        throw const SxException('sxRequestFailed');
      }
    }
    if (slow) await pause(1200);
    if (reject) throw const SxException('sxRequestFailed');
    final item = submissions.length + 1;
    if (stalled) {
      submissions[item] = 'sndNew';
      return item;
    }
    submissions[item] = failUpload ? 'sndError' : 'sndSent';
    if (!failUpload && !hold) {
      other.frames.add(text);
      if (other.notifications?.hasListener == true) {
        other.notifications!.add(null);
      }
    }
    return item;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Two independent authenticated conversations. The first can lose the
// return path even when its uploads appear successful to the relay.
class _PartiallyRestored extends Mailbox {
  @override
  Future<List<SxContact>> contacts() async => [
    (id: 77, connection: 77, latest: 0, name: '', unread: 0),
    ...await super.contacts(),
  ];

  @override
  Future<({int cursor, List<String> frames})> packets(int id, int after) async {
    if (id == 77) return (cursor: after, frames: <String>[]);
    return super.packets(id, after);
  }
}

class _OneFailingInbox extends _PartiallyRestored {
  bool fail = true;
  @override
  Future<({int cursor, List<String> frames})> packets(int id, int after) async {
    if (fail && id == 77) throw const SxException('sxRequestFailed');
    return super.packets(id, after);
  }
}

class DualMailbox extends Mailbox {
  bool suspendPrimary = false;
  @override
  Future<bool?> subscription(int id, int connection) async =>
      suspendPrimary ? connection != 1 : null;

  final spare = <String>[];
  @override
  Future<List<SxContact>> contacts() async => [
    ...await super.contacts(),
    if (linked)
      (id: 4, connection: 2, latest: spare.length, name: '', unread: 0),
  ];
  @override
  Future<({int cursor, List<String> frames})> packets(int id, int after) async {
    if (id == 3) return super.packets(id, after);
    return (
      cursor: spare.length,
      frames: [for (final f in spare.skip(after)) f.substring(3)],
    );
  }

  @override
  Future<int> send(int id, String text) async {
    if (id != 4) return super.send(id, text);
    if (!running || !text.startsWith('M1.')) throw StateError('bad packet');
    final item = submissions.length + 1;
    submissions[item] = 'sndSent';
    (other as DualMailbox).spare.add(text);
    return item;
  }
}

// Native integration uses a private loopback broker exclusively.

// The real SDK fixture has no external route. Each SDK instance receives its
// own disposable loopback listener forwarding only to the actual isolated
// overlay bridge; revocation destroys every accepted stream. Proof here is
// ONLY for the fixture's SMP/XFTP operators, never public production gateways.
class _FixtureOverlayProvider implements OverlaySmpProvider {
  _FixtureOverlayProvider(this.wanted);
  final PrivateTransport wanted;
  @override
  Future<OverlaySmpLease?> acquire(OverlaySmpRequest request) async {
    if (!_liveOverlayFixture) throw StateError('isolated fixture only');
    if (request.transport != wanted || !request.current()) return null;
    final user = Platform.environment['MESSENGER_LAB_AUTH_USER']!;
    final pass = Platform.environment['MESSENGER_LAB_AUTH_PASS']!;
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <Socket>{};
    var revoked = false;
    void revoke() {
      if (revoked) return;
      revoked = true;
      for (final socket in sockets.toList()) { socket.destroy(); }
      sockets.clear();
      unawaited(listener.close());
    }
    if (!request.current()) { revoke(); return null; }
    listener.listen((client) async {
      if (revoked || !request.current()) { client.destroy(); return; }
      sockets.add(client);
      Socket? peer;
      void fail() {
        client.destroy();
        sockets.remove(client);
        final upstream = peer;
        if (upstream != null) {
          upstream.destroy();
          sockets.remove(upstream);
        }
      }
      try {
        final upstream = peer = await Socket.connect(
          InternetAddress.loopbackIPv4,
          _mixedOverlayFixture && wanted == PrivateTransport.lokinet ? 9151 : 9150,
          timeout: const Duration(seconds: 3),
        );
        sockets.add(upstream);
        if (revoked || !request.current()) { fail(); return; }
        var ended = 0;
        void forward(Socket input, Socket output) {
          late StreamSubscription<Uint8List> sub;
          sub = input.listen((bytes) {
            if (revoked || !request.current()) { fail(); return; }
            try {
              sub.pause();
              output.add(bytes);
              output.flush().then((_) {
                if (!revoked) sub.resume();
              }, onError: (Object _) => fail());
            } catch (_) { fail(); }
          }, onDone: () {
            unawaited(output.close());
            if (++ended == 2) fail();
          }, onError: (Object _) => fail(), cancelOnError: true);
        }
        forward(client, upstream);
        forward(upstream, client);
      } catch (_) { fail(); }
    }, onError: (Object _) => revoke());
    return OverlaySmpLease(
      request: request, port: listener.port, username: user, password: pass,
      lokinet: const LokinetReadiness(
          nativeVerified: true, exitVerified: true, peerVerified: false,
          smpVerified: true, xftpVerified: true, signalingVerified: true),
      veilid: const VeilidReadiness(
          nativeVerified: true, privateRouteVerified: true,
          gatewayAuthenticated: true, exitVerified: true,
          smpVerified: true, xftpVerified: true, signalingVerified: true),
      live: () => !revoked, revoke: revoke,
    );
  }
}

class LocalEngine extends SimplexChat {
  LocalEngine(this.native, this.smp, {String? folder})
    : super(native, filesFolder: folder);
  final NativeSimplex native;
  final String smp;
  String? secondary;
  @override
  Future<({int connection, String link})> invite({String? host}) => super
      .invite(host: host ?? (secondary == null ? null : smp.split('@').last));
  @override
  Future<int> join(String link, {String? host}) => super.join(
    link,
    host: host ?? (secondary == null ? null : smp.split('@').last),
  );
  bool configured = false;

  // Dedicated isolated test only: exercise the exact checked SDK
  // activation API on the local packet fixture, never a public exit.
  @override
  Future<void> configureProxy(int? port) async {
    if (_liveOverlayFixture) throw StateError('live fixture must use a verified overlay lease, not pretend Tor');
    final user = Platform.environment['MESSENGER_LAB_AUTH_USER'];
    final pass = Platform.environment['MESSENGER_LAB_AUTH_PASS'];
    if (port == null || (user == null && pass == null)) {
      return super.configureProxy(port);
    }
    if (user == null || pass == null) {
      throw StateError('missing isolated proxy credential');
    }
    if (Platform.environment['MESSENGER_LAB_PROXY_CONTRACT'] == 'veilid') {
      // These flags describe the closed fixture's disposable services,
      // NOT a verified public production exit. The live overlay lab also
      // exercises the native SDK over its restricted peer gateway.
      await configureVeilidProxy(port,
        profile: TransportProfile.performance,
        readiness: const VeilidReadiness(
          nativeVerified: true, privateRouteVerified: true,
          gatewayAuthenticated: true, exitVerified: true,
          smpVerified: true, xftpVerified: true, signalingVerified: true,
        ),
        username: user, password: pass, current: () => true,
      );
      expect(configuredProxyTransport, PrivateTransport.veilid);
    } else {
      await configureLokinetProxy(port,
        profile: TransportProfile.balanced,
        readiness: const LokinetReadiness(
          nativeVerified: true, exitVerified: true, peerVerified: false,
          smpVerified: true, xftpVerified: true, signalingVerified: true,
        ),
        username: user, password: pass, current: () => true,
      );
      expect(configuredProxyTransport, PrivateTransport.lokinet);
    }
  }

  @override
  Future<SxPolicy> prepare() async {
    await super.prepare();
    return localPolicy;
  }

  @override
  Future<void> start() async {
    await super.start();
    if (configured) return;
    final groups =
        (await native.command('/_servers 1'))['result']['userServers'] as List;
    for (final group in groups) {
      for (final server in group['smpServers']) {
        server['enabled'] = false;
      }
    }
    groups.singleWhere((g) => g['operator'] == null)['smpServers'] = [
      {
        'server': smp,
        'preset': false,
        'enabled': true,
        'roles': {},
        'deleted': false,
      },
    ];
    final xftpPath = Platform.environment['TEST_XFTP_FILE'];
    if (xftpPath != null) {
      final server = File(xftpPath).readAsStringSync().trim();
      if (!RegExp(r'^xftp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(server)) {
        throw StateError('Loopback only');
      }
      for (final group in groups) {
        for (final x in group['xftpServers']) {
          x['enabled'] = false;
        }
      }
      groups.singleWhere((g) => g['operator'] == null)['xftpServers'] = [
        {
          'server': server,
          'preset': false,
          'enabled': true,
          'roles': {},
          'deleted': false,
        },
      ];
    }
    final file = Platform.environment['TEST_SMP_SECOND'];
    if (file != null) {
      final server = File(file).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.[12]:[0-9]+$').hasMatch(server)) {
        throw StateError('Loopback only');
      }
      secondary = server;
      groups.singleWhere((g) => g['operator'] == null)['smpServers'].add({
        'server': server,
        'preset': false,
        'enabled': true,
        'roles': {},
        'deleted': false,
      });
    }
    final setup = await native.command('/_servers 1 ${jsonEncode(groups)}');
    if (setup['result']?['type'] != 'cmdOk') {
      throw StateError('Server setup failed');
    }
    configured = true;
  }
}

void path(User u, String name, int gen) =>
    u.mesh.emit('networkRoute', {'kind': name, 'generation': gen});

// Wire-format fixture only. Real key operations run in SignalPostQuantumTest.
class _InviteMesh extends StableMesh implements SignalPreKeys {
  int issued = 0;
  int accepted = 0;

  @override
  Future<({Uint8List card, Uint8List single})> signalInvite(
    Uint8List peer,
  ) async {
    final card = (await signalInit()).bundle;
    final single = Uint8List.fromList(card);
    ByteData.sublistView(single).setUint32(139, 0x40000000 + ++issued);
    return (card: card, single: single);
  }

  @override
  Future<String> signalAccept(Uint8List card, Uint8List single) {
    expect(single.sublist(5, 38), card.sublist(5, 38));
    expect(
      ByteData.sublistView(single).getUint32(139),
      greaterThanOrEqualTo(0x40000000),
    );
    accepted++;
    return signalAddContact(single);
  }

  @override
  Future<bool> signalProtected(Uint8List peer) async => false;
  @override
  Future<bool> signalValidate(Uint8List card) async => true;
}

Future<User> phone(
  String name,
  SimplexChat client, {
  StableMesh? device,
  TorGateway? gateway,
  MemoryRawStore? storage,
  bool legacy = true,
  PrivateTransport? fixtureTransport,
}) async {
  final wanted = fixtureTransport ?? _fixtureRoute();
  final mesh = device ?? StableMesh();
  final core = Core(
    mesh: mesh,
    torGateway: gateway ?? (client is Mailbox || client is LocalEngine ? MailboxGateway() : null),
    legacyRouteAdapters: legacy,
    raw: storage ?? MemoryRawStore(),
    timing: {
      ...timing,
      'smpPoll': 120,
      'localAck': 500,
      'resend': 1200,
      'smpReview': client is LocalEngine ? 15000 : 400,
      'smpRetry': client is LocalEngine ? 120000 : 3000,
    },
    mobileFactory: () async => client,
    overlaySmpProvider: _liveOverlayFixture && client is LocalEngine
        ? _FixtureOverlayProvider(wanted) : null,
    notifier: (_) {},
  );
  await core.init();
  addTearDown(core.close);
  await core.createProfile(name);
  if (_liveOverlayFixture && client is LocalEngine) {
    await core.changeSecurityProfile(
      wanted == PrivateTransport.veilid
          ? SecurityProfile.performance : SecurityProfile.balanced,
    );
  }
  final u = User(mesh, core, core.state.profile!.ripploId, core.myInviteLink());
  path(u, 'wifi', 1);
  return u;
}

Future<(User, User)> pair(
  SimplexChat one,
  SimplexChat two, {
  TorGateway? gateway,
  TorGateway? secondGateway,
  bool legacy = true,
}) async {
  final a = await phone('Ana', one, gateway: gateway, legacy: legacy,
      fixtureTransport: _fixtureRoute());
  final b = await phone('Ion', two, gateway: secondGateway, legacy: legacy,
      fixtureTransport: _fixtureRoute(second: true));
  await a.core.addContactFromLink(b.link);
  await unlock(a, b);
  connect(a.mesh, b.mesh);
  await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
  expect(one.running || two.running, false);
  final both = [a, b]..sort((x, y) => x.id.compareTo(y.id));
  for (final u in both) {
    await u.core.mobile.enable(await u.core.mobile.policy());
  }
  await waitFor(
    () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
    18000,
  );
  if (_liveOverlayFixture) {
    final wantedA = _fixtureRoute(), wantedB = _fixtureRoute(second: true);
    expect(a.core.verifiedMessageTransport, wantedA);
    expect(b.core.verifiedMessageTransport, wantedB);
    debugPrint('PASS: active Messenger SDK coordinator selected ${wantedA.name}/${wantedB.name}');
  }
  return (a, b);
}

Future<void> remotePair(
  SimplexChat one,
  SimplexChat two, {
  StableMesh? owner,
  StableMesh? guest,
}) async {
  final a = await phone('Ana', one, device: owner),
      b = await phone('Ion', two, device: guest);
  a.mesh.offline = b.mesh.offline = true;
  for (final u in [a, b]) {
    path(u, 'mobile', 2);
    await waitFor(() => u.core.internet.path.name == 'mobile');
    await u.core.mobile.enable(await u.core.mobile.policy(), invitation: true);
  }
  final url = await a.core.mobile.createInvite();
  final parsed = parseRemoteInvite(url)!;
  expect(parsed.id, a.id);
  expect(parsed.name, 'Ana');
  expect(url.length, lessThan(4096));
  expect(
    () => parseRemoteInvite(url.substring(0, url.length - 2)),
    throwsA(isA<RipploError>()),
  );
  await expectLater(
    a.core.addContactFromLink(url),
    throwsA(isA<RipploError>()),
  );
  expect(b.state.contacts, isEmpty);
  path(a, 'none', 3);
  await waitFor(() => a.core.internet.path.name == 'none' && !one.running);
  await b.core.addContactFromLink('Messenger\n$url');
  expect(b.core.mobile.joining(a.id), isTrue);
  final queued = await b.core.sendText(a.id, 'Scris înainte de asociere');
  expect(queued.status, isNot('delivered'));
  expect(a.core.contactOf(b.id), isNull);
  path(a, 'wifi', 4);
  await waitFor(
    () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
    24000,
  );
  await waitFor(() => queued.status == 'delivered', 14000);
  expect(a.state.msgs(b.id)!.where((m) => m.text == queued.text), hasLength(1));
  expect(a.core.mobile.pendingInvites, 0);
  await a.core.mobile.revokeInvites();
  for (final (u, other) in [(b, a), (a, b)]) {
    expect(u.state.neighbors, isEmpty);
    expect(u.core.contactOf(other.id)!.verification, 'none');
    expect(u.core.contactOf(other.id)!.card, isNotEmpty);
    final m = await u.core.sendText(other.id, 'Salut ${other.id}');
    await waitFor(() => m.status == 'delivered', 14000);
    expect(m['deliveryRoute'], 'smp');
    final received = other.state
        .msgs(u.id)!
        .singleWhere((msg) => msg.text == 'Salut ${other.id}');
    final reaction = await other.core.react(u.id, received.id, '👍');
    await waitFor(() => reaction.status == 'delivered', 14000);
    final answer = u.state.msgs(other.id)!.lastWhere((msg) => msg.text == '👍');
    expect(answer.re?['mid'], m.id);
    expect(answer.re?['text'], isNull);
    expect(answer['reaction'], 1);
  }
}

Future<void> offline(SimplexChat one, SimplexChat two, {bool legacy = true}) async {
  final (a, b) = await pair(one, two, legacy: legacy);
  if (!legacy) {
    expect(a.core.mobile.automaticRoutes, isFalse);
    expect(b.core.mobile.automaticRoutes, isFalse);
  }
  final local = await a.core.sendText(b.id, 'aproape');
  await waitFor(() => local.status == 'delivered');
  // Performance intentionally prefers a trusted local Wi-Fi neighbor. Only
  // the live Performance fixture should exercise this additional behavior.
  // In mixed profiles the recipient's acknowledgement may choose SMP even
  // if the sender preferred local Wi-Fi. Both are legitimate local policy.
  final livePerformance = _liveOverlayFixture && _fixtureRoute() == PrivateTransport.veilid;
  expect(local['deliveryRoute'], livePerformance
      ? (_mixedOverlayFixture ? anyOf('localWifi', 'smp') : 'localWifi') : 'smp');
  if (two is Mailbox) expect(two.frames, hasLength(1));
  a.mesh.offline = b.mesh.offline = true;
  for (final (u, peer) in [(a, b), (b, a)]) {
    u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
    path(u, 'mobile', 2);
  }
  await waitFor(() => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty);
  await waitFor(
    () =>
        b.core.internet.path.name == 'mobile' && b.core.mobile.available(a.id),
  );
  if (one is Mailbox) {
    await waitFor(
      () => one.networks.contains('cellular/true') && one.reconnects > 0,
    );
  }
  await waitFor(
    () =>
        a.core.internet.path.name == 'mobile' && a.core.mobile.available(b.id),
  );
  if (_liveOverlayFixture) {
    expect(a.core.verifiedMessageTransport, _fixtureRoute());
    expect(b.core.verifiedMessageTransport, _fixtureRoute(second: true));
  }
  final forward = await a.core.sendText(b.id, 'mesaj prin date');
  await waitFor(() => forward.status == 'delivered');
  final reverse = await b.core.sendText(a.id, 'răspuns prin date');
  await waitFor(() => reverse.status == 'delivered');
  if (_liveOverlayFixture) {
    expect(forward['deliveryRoute'], 'smp');
    expect(reverse['deliveryRoute'], 'smp');
    debugPrint('PASS: offline radios, bidirectional SMP after Wi-Fi/mobile rebind');
  }
  expect(
    a.state.msgs(b.id)!.where((m) => m.text == reverse.text),
    hasLength(1),
  );
  expect(
    b.state.msgs(a.id)!.where((m) => m.text == forward.text),
    hasLength(1),
  );
  if (one is LocalEngine && one.secondary != null) {
    await waitFor(
      () =>
          a.core.mobile.routeCount(b.id) > 1 &&
          b.core.mobile.routeCount(a.id) > 1,
      25000,
    );
    final contacts = await one.contacts();
    final hosts = await Future.wait(
      contacts.map((c) => one.contactServers(c.id)),
    );
    expect(hosts.expand((x) => x).toSet().length, 2);
    final ready = Platform.environment['TEST_STOP_PRIMARY_MARKER'];
    if (ready != null) {
      File(ready).writeAsStringSync('ready');
      await waitFor(() => File('$ready.stopped').existsSync());
      final m = await a.core.sendText(b.id, 'după oprirea releului');
      await waitFor(() => m.status == 'delivered', 20000);
      expect(b.state.msgs(a.id)!.where((v) => v.text == m.text), hasLength(1));
      expect(m['deliveryRoute'], 'smp');
      return;
    }
  }
  path(b, 'none', 3);
  await waitFor(() => !two.running);
  final msg = await a.core.sendText(b.id, 'Fără Wi-Fi 👋');
  await waitFor(() => msg['smpAt'] != null);
  await waitFor(() => msg.awaitingRelay);
  expect(msg.status, isNot('delivered'));
  expect(a.state.outbox.containsKey(msg.id), true);
  if (one is LocalEngine) {
    await waitFor(() => msg.relaySubmitted);
  }
  path(a, 'none', 3);
  await waitFor(() => !one.running);
  path(b, 'mobile', 4);
  await waitFor(() => b.state.msgs(a.id)?.any((m) => m.text == msg.text));
  expect(msg.status, isNot('delivered'));
  path(a, 'mobile', 4);
  await waitFor(() => msg.status == 'delivered');
  expect(a.state.outbox.containsKey(msg.id), false);
  expect(b.state.msgs(a.id)!.where((m) => m.text == msg.text), hasLength(1));
  expect(
    b.state.msgs(a.id)!.where((m) => m.text?.startsWith('M1.') == true),
    isEmpty,
  );
}

class _Local implements SimplexTransport {
  String acceptance = 'required';
  bool rejectInvite = false;
  List<Map> groups = [];
  final calls = <String>[];
  static const invitation = 'simplex:/invitation#/?v=6-8&smp=test';
  bool known = false;
  @override
  Future<bool> drain() async => false;
  @override
  Future<Map> command(String cmd) async {
    calls.add(cmd);
    Map ok(String type, [Map extra = const {}]) => {
      'result': {'type': type, ...extra},
    };
    if (cmd == '/u') {
      return {
        'error': {
          'errorType': {'type': 'noActiveUser'},
        },
      };
    }
    if (cmd == '/_get item info @7 42') {
      return ok('chatItemInfo', {
        'chatItem': {
          'chatItem': {
            'meta': {
              'itemId': 42,
              'itemStatus': {
                'type': 'sndWarning',
                'agentError': {'type': 'quota'},
              },
            },
          },
        },
      });
    }
    if (cmd == '/_servers 7') {
      return ok('userServers', {'userServers': groups});
    }
    if (cmd.startsWith('/_servers 7 ')) {
      groups = (jsonDecode(cmd.substring(12)) as List).cast<Map>();
      return ok('cmdOk');
    }
    if (cmd == '/_operators') {
      return ok('serverOperatorConditions', {
        'conditions': {
          'serverOperators': [
            for (final i in [1, 2])
              {
                'operatorId': i,
                'enabled': true,
                'tradeName': i == 1 ? 'SimpleX Chat' : 'Flux',
                'conditionsAcceptance': {'type': acceptance},
              },
            {'enabled': false, 'operatorId': 3},
          ],
        },
      });
    }
    if (cmd == '/_conditions') {
      return ok('usageConditions', {
        'usageConditions': {'conditionsId': 2},
        'conditionsText': 'Terms',
      });
    }
    if (cmd.startsWith('/_create user ')) {
      return ok('activeUser', {
        'user': {'localDisplayName': 'Ana', 'userId': 7},
      });
    }
    if (cmd == '/_accept_conditions 2 1,2') {
      return ok('serverOperatorConditions');
    }
    if (cmd == '/_start main=on') return ok('chatStarted');
    if (cmd == '/_stop') return ok('chatStopped');
    if (cmd.startsWith('/_send ')) {
      return ok('newChatItems', {
        'chatItems': [
          {
            'chatItem': {
              'meta': {'itemId': 9},
            },
          },
        ],
      });
    }
    if (cmd.startsWith('/_connect plan')) {
      return ok('connectionPlan', {
        'connectionPlan': {
          'type': 'invitationLink',
          'invitationLinkPlan': {'type': known ? 'known' : 'ok'},
        },
        'connLink': {'connFullLink': invitation},
      });
    }
    if (cmd == '/_connect 7 incognito=on') {
      if (rejectInvite) return ok('error');
      return ok('invitation', {
        'connLinkInvitation': {'connFullLink': invitation},
      });
    }
    if (cmd == '/_connect 7 incognito=on $invitation') {
      return ok('sentConfirmation', {
        'connection': {'pccConnId': 42},
      });
    }
    return {
      'error': {'type': 'error'},
    };
  }
}

void main() {
  test('preset infrastructure refuses unverified or absent Tor', () async {
    final native = _Local();
    final engine = SimplexChat(native, operatorTerms: 'updated terms');
    final policy = await engine.prepare();
    expect(policy.text, 'updated terms');
    await engine.create('Ana');
    await expectLater(engine.configureProxy(null), throwsStateError);
    await expectLater(engine.start(), throwsStateError);
    expect(native.calls.any((cmd) => cmd.startsWith('/_start')), false);
    final before = native.calls.length;
    for (final started in [false, true]) {
      engine.running = started;
      await expectLater(engine.send(7, 'private'), throwsStateError);
      await expectLater(engine.invite(), throwsStateError);
      await expectLater(engine.reconnect(), throwsStateError);
      await expectLater(engine.network('wifi', online: true), throwsStateError);
    }
    engine.filesReady = true;
    await expectLater(engine.receiveFile(
      const SxFile(1, 2, 128, 'private', 'rcvInvitation', 'X1.', false, null),
    ), throwsStateError);
    expect(native.calls.length, before);
  });
  late _Local local;
  late SimplexChat client;
  setUp(() {
    local = _Local();
    client = SimplexChat(local);
  });

  for (final (owner, guest) in [(true, true), (true, false), (false, true)]) {
    test('remote invitation prekeys owner=$owner guest=$guest', () async {
      final one = Mailbox(), two = Mailbox();
      one.other = two;
      two.other = one;
      final a = _InviteMesh(), b = _InviteMesh();
      await remotePair(
        one,
        two,
        owner: owner ? a : null,
        guest: guest ? b : null,
      );
      final v2 = owner && guest;
      expect(one.frames.any((x) => x.startsWith('J2.')), v2);
      expect(two.frames.any((x) => x.startsWith('A2.')), v2);
      for (final mesh in [a, b]) {
        expect(mesh.issued, v2 ? 1 : 0);
        expect(mesh.accepted, v2 ? 1 : 0);
      }
    });
  }

  test(
    'remote invitation with no shared network, two-way SMP receipts',
    () async {
      final a = Mailbox(), b = Mailbox();
      a.other = b;
      b.other = a;
      await remotePair(a, b);
    },
  );
  for (final restore in [false, true]) {
    test('204 existing contacts recover automatically, wifi and mobile, reserve=$restore', () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ada', x, legacy: false);
      final b = await phone('Ana', y, legacy: false);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      var dropped = 0;
      if (!restore) {
        connect(a.mesh, b.mesh);
        await waitFor(() => [a,b].every((u) =>
            u.state.neighbors.any((n) => n['card'] != null)));
      }
      for (final (u, peer) in [(a, b), (b, a)]) {
        await u.core.setVerified(peer.id, 'manual');
        if (restore) {
          x.linked = y.linked = true;
          final key = 'smpFallback/${u.id}/${peer.id}';
          await u.core.db.put('kv', '$key/spares', {'reserve': 1});
          await u.core.db.put('kv', '$key/1', {'conn': 1, 'cursor': 0});
        } else {
          u.mesh.sendHook = (_) async { dropped++; return 0; };
        }
      }
      await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
      if (!restore) {
        await waitFor(() => dropped >= 2);
        a.mesh.sendHook = b.mesh.sendHook = null;
      }
      bool ready() => a.core.mobile.available(b.id) && b.core.mobile.available(a.id);
      await waitFor(ready, 12000);
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
        await u.core.saveSettings({'readReceipts': true});
      }
      path(b, 'mobile', 2);
      final m = await a.core.sendText(b.id, 'wifi to cellular');
      await waitFor(() => m.status == 'delivered', 12000);
      expect(m['deliveredViaTor'], true);
      b.core.markRead(a.id);
      await waitFor(() => m['readByPeer'] == true, 10000);
      for (final u in [a, b]) {
        await u.core.changeSecurityProfile(SecurityProfile.maximum);
      }
      final reply = await b.core.sendText(a.id, 'private reply');
      await waitFor(() => reply.status == 'delivered', 15000);
      expect(reply['deliveredViaTor'], true);
      expect(a.state.msgs(b.id)!.where((m) => m.text == reply.text), hasLength(1));
    }, timeout: const Timeout(Duration(seconds: 70)));
  }

  for (final onOwner in [true, false]) {
    test('208 QR repairs one-sided SMP without nearby discovery owner=$onOwner', () async {
      final x = onOwner ? _PartiallyRestored() : Mailbox();
      final y = onOwner ? Mailbox() : _PartiallyRestored();
      x.other = y;
      y.other = x;
      final a = await phone('Ada', x, legacy: false);
      final b = await phone('Dan', y, legacy: false);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      final before = a.state.msgs(b.id)!.map((m) => m.id).toSet();
      final old = onOwner ? a : b;
      final other = onOwner ? b : a;
      final key = 'smpFallback/${old.id}/${other.id}';
      await old.core.db.put('kv', key, {'conn': 77, 'cursor': 42});
      for (final (u, peer) in [(a, b), (b, a)]) {
        await u.core.setVerified(peer.id, 'manual');
        u.mesh.offline = true;
        path(u, 'mobile', 2);
        await u.core.changeSecurityProfile(SecurityProfile.maximum);
        await u.core.mobile.enable(localPolicy, only: peer.id);
      }
      await waitFor(() => old.core.mobile.available(other.id));
      final invite = await a.core.mobile.contactInvitation();
      expect(a.core.mobile.invitationActive(invite), true);
      expect(() => pairedQr(b.link, invite), throwsA(isA<RipploError>()));
      final code = pairedQr(a.link, invite);
      final assembled = createAssembler();
      String? result;
      for (final part in splitLink(code).reversed) {
        result = assembled.add(part)?['link'] as String?;
      }
      expect(result, code);
      expect(readPairedQr(result!).local, a.link);
      expect(readPairedQr(a.link).remote, isNull);
      await b.core.addContactFromLink(readPairedQr(result).remote!);
      await waitFor(() => old.core.mobile.routeCount(other.id) == 2 &&
          other.core.mobile.available(old.id), 16000);
      for (final (u, peer) in [(a, b), (b, a)]) {
        final m = await u.core.sendText(peer.id, '208 mobile ${u.id}');
        await waitFor(() => m.status == 'delivered', 12000);
        expect(m['deliveredViaTor'], true);
        expect(peer.state.msgs(u.id)!.where((r) => r.text == m.text), hasLength(1));
        expect(u.core.mobile.selected('unrelated'), false);
        expect(u.state.neighbors, isEmpty);
      }
      expect(a.state.msgs(b.id)!.map((m) => m.id).toSet().containsAll(before), true);
      expect((await old.core.db.get('kv', key) as Map)['conn'], 77);
      expect(a.core.mobile.invitationActive(invite), false);
    }, timeout: const Timeout(Duration(seconds: 55)));
  }

  test('208 unsupported stored bridge never falls through to plain SMP', () async {
    final x = Mailbox();
    final a = await phone('Ana', x, legacy: false);
    a.state.settings['torBridges'] = true;
    await a.core.mobile.enable(localPolicy);
    expect(a.core.mobile.unsupportedBridge, true);
    expect(a.core.mobile.torReady, false);
    expect(x.running, false);
    expect(a.core.mobile.deliveryReport(), contains('unsupportedBridge=true'));
    await a.core.changeSecurityProfile(SecurityProfile.balanced);
    a.core.mobile.reconnect();
    await waitFor(() => a.core.mobile.torReady);
    expect(x.proxy, isNotNull);
  });

  test('225 idle SMP backoff skips empty wakes but a new route syncs immediately', () async {
    final x = _Unavailable();
    final a = await phone('Ada', x, legacy: false);
    final relay = a.core.mobile;
    a.core.timing['smpBackground'] = 80;
    await relay.enable(localPolicy);
    await waitFor(() => relay.torReady);
    a.mesh.emit('relayVisibility', {'background': true});
    x.fail = true;
    path(a, 'mobile', 2);
    await waitFor(() => relay.failed);
    int metric(String key) => int.parse(
      RegExp('$key=([0-9]+)').firstMatch(relay.deliveryReport())![1]!,
    );
    final wakes = metric('timerWakes');
    expect(metric('intervalMs'), greaterThan(2000));
    await pause(360);
    expect(metric('timerWakes'), wakes);
    x.fail = false;
    path(a, 'wifi', 3);
    await waitFor(() => relay.torReady && !relay.failed, 2200);
    expect(a.core.internet.generation, 3);
    expect(metric('intervalMs'), lessThan(2000));
  });

  test('211 low power only stretches idle sweeps', () {
    expect(MobileFallback.quietSweep(2000, 0, lowPower: true, busy: false), 16000);
    expect(MobileFallback.quietSweep(2000, 0, lowPower: true, busy: true), 8000);
    expect(MobileFallback.quietSweep(2000, 0, lowPower: false, busy: false), 8000);
  });

  test('210 quiet polls slow down until interactive work resumes', () {
    int delay(int n) => MobileFallback.fallbackInterval(70, n, urgent: false);
    expect([delay(0), delay(6), delay(8), delay(16)], [70, 400, 1000, 1500]);
    expect(MobileFallback.fallbackInterval(70, 16, urgent: true), 70);
    expect(MobileFallback.fallbackInterval(2000, 16, urgent: false), 2000);
  });

  test('207 idle safety sweeps stay bounded and interactive work takes priority', () {
    expect(MobileFallback.idleSweep(2000, 8, busy: false), 16000);
    expect(MobileFallback.idleSweep(2000, 8, busy: true), 8000);
    expect(MobileFallback.idleSweep(2000, 0, busy: false), 8000);
  });

  test('207 late verification protects an idle route and repairs live index loss', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final a = await phone('Ada', x, legacy: false);
    final b = await phone('Dan', y, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    x.linked = y.linked = true;
    final key = 'smpFallback/${a.id}/${b.id}';
    for (final (u, peer) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      await u.core.db.put('kv', 'smpFallback/${u.id}/${peer.id}', {
        'conn': 1, 'cursor': 0, 'latest': 0,
      });
    }
    path(b, 'mobile', 2);
    await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
    await waitFor(() => a.core.mobile.available(b.id) && b.core.mobile.available(a.id));
    expect(await a.core.setVerified(b.id, 'manual'), isTrue);
    Future<bool> exists(String k) => a.core.db.has('kv', k);
    Future<void> untilSaved(String k) async {
      for (var i = 0; i < 80 && !await exists(k); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await a.core.mobile.sync();
      }
      expect(await exists(k), isTrue);
    }
    await untilSaved('$key/route207');
    await a.core.db.del('kv', key);
    await untilSaved(key);
    expect((await a.core.db.get('kv', key) as Map)['conn'], 1);
    final msg = await b.core.sendText(a.id, 'after live restore');
    await waitFor(() => msg.status == 'delivered');
    expect(a.state.msgs(b.id)!.where((m) => m.text == msg.text), hasLength(1));
  }, timeout: const Timeout(Duration(seconds: 60)));

  for (final mismatch in ['none', 'identity', 'native']) {
    test('207 distant verified contacts recover a lost index, mismatch=$mismatch', () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ada', x, legacy: false);
      final b = await phone('Dan', y, legacy: false);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      x.linked = y.linked = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        await u.core.setVerified(peer.id, 'manual');
        u.mesh.offline = true;
        final key = 'smpFallback/${u.id}/${peer.id}';
        await u.core.db.put('kv', '$key/route207', {
          'conn': 1, 'cursor': 0, 'native': mismatch == 'native' ? 77 : 3,
          'ik': mismatch == 'identity' ? 'different' : u.core.contactOf(peer.id)!.ik,
        });
      }
      path(b, 'mobile', 2);
      await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
      final key = 'smpFallback/${a.id}/${b.id}';
      if (mismatch != 'none') {
        await a.core.mobile.sync();
        await b.core.mobile.sync();
        expect(a.core.mobile.available(b.id), isFalse);
        expect(await a.core.db.has('kv', key), isFalse);
        return;
      }
      await waitFor(() => a.core.mobile.available(b.id) && b.core.mobile.available(a.id));
      final msg = await a.core.sendText(b.id, 'automatic remote recovery');
      await waitFor(() => msg.status == 'delivered');
      expect(msg['deliveredViaTor'], true);
      expect(b.state.msgs(a.id)!.where((m) => m.text == msg.text), hasLength(1));
      expect((await a.core.db.get('kv', key) as Map)['conn'], 1);
    }, timeout: const Timeout(Duration(seconds: 60)));
  }

  for (final mismatch in ['missing', 'identity', 'native', 'pending']) {
    test('214 zero routes never guess a binding with $mismatch', () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ada', x, legacy: false);
      final b = await phone('Dan', y, legacy: false);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      await a.core.setVerified(b.id, 'manual');
      a.mesh.offline = b.mesh.offline = true;
      path(a, 'mobile', 2);
      final key = 'smpFallback/${a.id}/${b.id}';
      if (mismatch != 'missing') {
        await a.core.db.put('kv', key, {'conn': 77, 'cursor': 42,
          if (mismatch == 'pending') 'replyPending': true});
        await a.core.db.put('kv', '$key/route207', {
          'conn': 1, 'cursor': 0, 'native': mismatch == 'native' ? 99 : 3,
          'ik': mismatch == 'identity' ? 'other' : a.core.contactOf(b.id)!.ik,
        });
      }
      x.linked = y.linked = true;
      await a.core.mobile.enable(localPolicy);
      await waitFor(() => a.core.mobile.monitorRoute(b.id) == 'pair212');
      final msg = await a.core.sendText(b.id, 'stay queued');
      await a.core.mobile.diagnoseAndRepair(b.id);
      expect(a.core.mobile.routeCount(b.id), 0);
      expect(a.core.mobile.confirmedRecently(b.id), isFalse);
      expect(await a.core.db.isQueued(msg.id), true);
      expect(await a.core.db.has('kv', '$key/spares'), false);
      expect(y.frames, isEmpty);
      if (mismatch == 'missing') {
        expect(a.core.mobile.routeDetail(b.id), 'absent214');
      }
    });
  }

  test('206 background restores a known nearby contact after missed discovery', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _SnapshotMesh(), right = _SnapshotMesh();
    final a = await phone('Ada', x, device: left, legacy: false);
    final b = await phone('Ana', y, device: right, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    for (final (u, peer) in [(a, b), (b, a)]) {
      await u.core.setVerified(peer.id, 'manual');
      u.mesh.emit('relayVisibility', {'background': true});
      u.mesh.neighbors.addAll([peer.mesh.node, 'unknown']);
      u.core.helloCards[peer.mesh.node] = {'id': peer.id};
    }
    await pause(50);
    await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
    await waitFor(() => a.core.mobile.available(b.id) &&
        b.core.mobile.available(a.id), 18000);
    for (final u in [a, b]) {
      expect(u.state.neighbors.any((n) => n.node == 'unknown'), false);
      expect(u.core.mobile.pendingInvites, 0);
    }
    expect(left.snapshots + right.snapshots, greaterThan(0));
  });

  for (final disconnect in [true, false]) {
    test('206 background catches a missing wake without a foreground transition, disconnect=$disconnect', () async {
      final x = Mailbox(), y = Mailbox();
      final events = StreamController<void>.broadcast();
      x.other = y;
      y.other = x;
      y.activity = events.stream;
      final (a, b) = await pair(x, y, legacy: false);
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      }
      await waitFor(() => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty);
      b.core.timing['smpBackground'] = 30000;
      b.mesh.emit('relayVisibility', {'background': true});
      await pause(100);
      final before = y.frames.length;
      final m = await a.core.sendText(b.id, 'screen off');
      await waitFor(() => y.frames.length > before);
      if (disconnect) {
        await events.close();
      } else {
        b.mesh.emit('relayIdleExit', {});
      }
      await waitFor(() => m.status == 'delivered', 4000);
      expect(b.state.msgs(a.id)!.where((row) => row.text == m.text), hasLength(1));
      if (!events.isClosed) await events.close();
    });
  }

  test('214 dormant checkpoint permits authenticated nearby pairing from zero routes', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _SnapshotMesh(), right = _SnapshotMesh();
    final a = await phone('Ada', x, device: left, legacy: false);
    final b = await phone('Ana', y, device: right, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    for (final (u, peer) in [(a, b), (b, a)]) {
      await u.core.setVerified(peer.id, 'manual');
      final key = 'smpFallback/${u.id}/${peer.id}';
      await u.core.db.put('kv', '$key/route207', {
        'conn': 77, 'cursor': 42, 'native': 73, 'ik': u.core.contactOf(peer.id)!.ik,
      });
      expect(u.state.neighbors, isEmpty);
    }
    await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
    await waitFor(() => a.core.mobile.monitorRoute(b.id) == 'pair212' &&
        b.core.mobile.monitorRoute(a.id) == 'pair212');
    expect(a.core.mobile.routeCount(b.id), 0);
    expect(b.core.mobile.routeCount(a.id), 0);
    connect(a.mesh, b.mesh);
    await waitFor(() => a.core.mobile.available(b.id) &&
        b.core.mobile.available(a.id), 18000);
    await waitFor(() => a.core.mobile.confirmedRecently(b.id) &&
        b.core.mobile.confirmedRecently(a.id), 12000);
    expect(a.core.mobile.monitorHint(b.id), 'd209Confirmed');
    expect(a.state.contact(b.id)!.identityVerified, true);
    expect(b.state.contact(a.id)!.identityVerified, true);
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('203 missed discovery events repair existing contacts without opening a chat', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _SnapshotMesh(), right = _SnapshotMesh();
    final a = await phone('Ada', x, device: left, legacy: false);
    final b = await phone('Ana', y, device: right, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    left.neighbors.add(right.node);
    right.neighbors.add(left.node);
    for (final (u, peer) in [(a, b), (b, a)]) {
      await u.core.setVerified(peer.id, 'manual');
      expect(u.state.neighbors, isEmpty);
    }
    await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
    await waitFor(() => a.core.mobile.available(b.id) &&
        b.core.mobile.available(a.id), 18000);
    final reads = left.snapshots + right.snapshots;
    for (var i = 0; i < 5; i++) {
      await a.core.mobile.sync();
      await b.core.mobile.sync();
    }
    expect(left.snapshots + right.snapshots, reads);
    expect(a.core.mobile.pendingInvites, 0);
    expect(b.core.mobile.pendingInvites, 0);
  });

  test('203 nearby opt-out prevents automatic discovery and route exchange', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _SnapshotMesh();
    final a = await phone('Ada', x, device: left, legacy: false);
    final b = await phone('Ana', y, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    await a.core.setVerified(b.id, 'manual');
    a.state.settings['nearbyOff'] = true;
    left.neighbors.add(b.mesh.node);
    final before = left.snapshots;
    await a.core.mobile.enable(localPolicy);
    await a.core.mobile.prepareCallRoute(b.id, tapped: true);
    await a.core.mobile.sync();
    expect(left.snapshots, before);
    expect(a.core.mobile.torReady, true);
    expect(a.core.mobile.contactStatus(b.id), 'rtcInvite');
    expect(a.core.mobile.available(b.id), false);
    expect(a.state.neighbors, isEmpty);
  });

  test('205 a failed inbox does not mark a second contact unavailable', () async {
    final x = _OneFailingInbox()..linked = true;
    final a = await phone('Ada', x, legacy: false);
    final b = await phone('Ana', Mailbox(), legacy: false);
    final c = await phone('Dan', Mailbox(), legacy: false);
    for (final (peer, slot) in [(b, 77), (c, 1)]) {
      await a.core.addContactFromLink(peer.link);
      await unlock(a, peer);
      await a.core.db.put('kv', 'smpFallback/${a.id}/${peer.id}', {'conn': slot});
      peer.mesh.offline = true;
    }
    a.mesh.offline = true;
    await a.core.mobile.enable(localPolicy);
    await waitFor(() => a.core.mobile.failed && a.core.mobile.contactReady(c.id));
    expect(a.core.mobile.contactStatus(b.id), 'net_retry');
    expect(a.core.mobile.contactStatus(c.id), 'mobileReady');
    x.fail = false;
    await waitFor(() => a.core.mobile.contactReady(b.id), 8000);
    expect(a.core.mobile.contactStatus(b.id), 'mobileReady');
  });

  test('205 Maximum Privacy recovers an expired confirmation after a handover', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _SnapshotMesh(), right = _SnapshotMesh();
    final a = await phone('Ada', x, device: left, legacy: false);
    final b = await phone('Ana', y, device: right, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    for (final (u, peer) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      await u.core.setVerified(peer.id, 'manual');
      await u.core.changeSecurityProfile(SecurityProfile.maximum);
      await u.core.db.put('kv', 'smpFallback/${u.id}/${peer.id}', {
        'conn': 77, 'cursor': 42, 'latest': 0,
        'replyPending': true, 'until': clock.now() - 60000,
      });
      await u.core.mobile.enable(localPolicy, only: peer.id);
      await waitFor(() => u.core.mobile.contactStatus(peer.id) == 'smpPrivateHint');
      expect(u.core.mobile.monitorRoute(peer.id), 'pair212');
      expect(u.core.mobile.monitorHint(peer.id), 'remote212');
      expect(u.core.mobile.contactReady(peer.id), false);
    }
    final scans = left.snapshots + right.snapshots;
    final link = await a.core.mobile.contactInvitation();
    await b.core.addContactFromLink(link);
    path(a, 'mobile', 2);
    await waitFor(() => a.core.mobile.contactReady(b.id) &&
        b.core.mobile.contactReady(a.id), 18000);
    final sent = await a.core.sendText(b.id, 'confirmed recovery');
    await waitFor(() => sent.status == 'delivered', 12000);
    expect(sent['deliveredViaTor'], true);
    expect(left.snapshots + right.snapshots, scans);
    expect(a.state.contact(b.id)!.identityVerified, true);
    expect(a.core.mobile.selected('unrelated'), false);
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('205 previously authorized reserve resumes in Maximum Privacy without a new invitation', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final a = await phone('Ada', x, legacy: false);
    final b = await phone('Ana', y, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    for (final (u, peer) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      await u.core.setVerified(peer.id, 'manual');
      await u.core.changeSecurityProfile(SecurityProfile.maximum);
      final key = 'smpFallback/${u.id}/${peer.id}';
      await u.core.db.put('kv', key, {'conn': 77, 'cursor': 42});
      await u.core.db.put('kv', '$key/spares', {'reserve': 1});
      await u.core.db.put('kv', '$key/1', {'conn': 1, 'cursor': 0});
      await u.core.mobile.enable(localPolicy, only: peer.id);
      await waitFor(() => u.core.mobile.contactStatus(peer.id) == 'smpPrivateHint');
      expect(u.core.mobile.monitorRoute(peer.id), 'pair212');
      expect(u.core.mobile.monitorHint(peer.id), 'remote212');
    }
    final queued = await a.core.sendText(b.id, 'restore automatically');
    x.linked = y.linked = true;
    path(b, 'mobile', 2);
    await waitFor(() => queued.status == 'delivered', 18000);
    expect(queued['deliveredViaTor'], true);
    expect(a.core.mobile.contactStatus(b.id), 'mobileReady');
    expect(x.joins + y.joins, isEmpty);
    expect(b.state.msgs(a.id)!.where((m) => m.text == queued.text), hasLength(1));
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('203 ordinary contact invitation recovers two stale routes without duplicating contacts', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final a = await phone('Ada', x, legacy: false);
    final b = await phone('Ana', y, legacy: false);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    for (final (u, other) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      await u.core.setVerified(other.id, 'manual');
      await u.core.db.put('kv', 'smpFallback/${u.id}/${other.id}', {
        'conn': 77, 'cursor': 42, 'latest': 0,
      });
      await u.core.mobile.enable(localPolicy);
      await u.core.mobile.sync();
      expect(u.core.mobile.paired(other.id), false);
    }
    final link = await a.core.mobile.contactInvitation();
    await b.core.addContactFromLink(link);
    await waitFor(() => a.core.mobile.available(b.id) &&
        b.core.mobile.available(a.id), 18000);
    for (final (u, other) in [(a, b), (b, a)]) {
      expect(u.state.contacts.keys, [other.id]);
      expect(u.state.contact(other.id)!.identityVerified, true);
      expect(u.state.msgs(other.id)!.any((m) => m.text == 'hi'), true);
    }
    final sent = await a.core.sendText(b.id, 'after migration');
    await waitFor(() => sent.status == 'delivered', 10000);
  }, timeout: const Timeout(Duration(seconds: 45)));

  for (final asymmetric in [false, true]) {
    test('196 verified peers rebuild missing SMP routes asymmetric=$asymmetric', () async {
      final x = asymmetric ? _PartiallyRestored() : Mailbox();
      final y = Mailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ada', x, legacy: false);
      final b = await phone('Ana', y, legacy: false);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      for (final (u, other) in [(a, b), (b, a)]) {
        await u.core.setVerified(other.id, 'manual');
        await u.core.db.put('kv', 'smpFallback/${u.id}/${other.id}', {
          'conn': 77, 'cursor': 42, 'latest': 0,
        });
        await u.core.mobile.enable(localPolicy);
      }
      expect(b.core.mobile.available(a.id), false);
      connect(a.mesh, b.mesh);
      await waitFor(() => x.linked && y.linked &&
          a.core.mobile.available(b.id) && b.core.mobile.available(a.id) &&
          a.core.mobile.routeCount(b.id) == (asymmetric ? 2 : 1), 20000);
      for (final (u, other) in [(a, b), (b, a)]) {
        final row = await u.core.db.get('kv', 'smpFallback/${u.id}/${other.id}') as Map;
        expect(row['conn'], 77);
        expect(row['cursor'], 42);
        expect(u.state.contact(other.id)!.identityVerified, true);
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
      }
      await waitFor(() => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty);
      final sent = await a.core.sendText(b.id, 'recovered 196');
      await waitFor(() => sent.status == 'delivered', 10000);
      expect(b.state.msgs(a.id)!.where((m) => m.text == 'recovered 196'), hasLength(1));
    }, timeout: const Timeout(Duration(seconds: 45)));
  }

  test('195 sharing an ordinary invitation pairs both phones without LAN', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final a = await phone('Ana', x), b = await phone('Mara', y);
    a.mesh.offline = b.mesh.offline = true;
    final local = await a.core.mobile.contactInvitation();
    expect(parseLink(local).id, a.id);
    expect(x.running, false);
    for (final u in [a, b]) {
      await u.core.mobile.enable(localPolicy, invitation: true);
    }
    final link = await a.core.mobile.contactInvitation();
    expect(parseRemoteInvite(link)?.id, a.id);
    expect(a.state.contacts, isEmpty);
    await b.core.addContactFromLink('Messenger\n$link');
    await waitFor(() => a.core.mobile.available(b.id) &&
        b.core.mobile.available(a.id), 18000);
    final msg = await b.core.sendText(a.id, 'paired');
    await waitFor(() => msg.status == 'delivered', 10000);
    expect(a.state.msgs(b.id)!.where((m) => m.text == 'paired'), hasLength(1));
  }, timeout: const Timeout(Duration(seconds: 45)));

  Future<(User, User)> invited(Mailbox one, Mailbox two) async {
    one.other = two;
    two.other = one;
    final a = await phone('Ana', one), b = await phone('Mara', two);
    a.mesh.offline = b.mesh.offline = true;
    for (final user in [a, b]) {
      await user.core.mobile.enable(localPolicy, invitation: true);
    }
    return (a, b);
  }

  test(
    'a J2 exchange rejects a valid older confirmation and a changed invitation key',
    () async {
      final one = Mailbox()..hold = true, two = Mailbox();
      one.other = two;
      two.other = one;
      final owner = _InviteMesh(), guest = _InviteMesh();
      final a = await phone('Ana', one, device: owner);
      final b = await phone('Dan', two, device: guest);
      for (final user in [a, b]) {
        user.mesh.offline = true;
        await user.core.mobile.enable(localPolicy, invitation: true);
      }
      final url = await a.core.mobile.createInvite();
      final ticket = parseRemoteInvite(url)!.ticket;
      await b.core.addContactFromLink(url);
      await waitFor(() => one.confirmationAttempts == 1);
      final row =
          await a.core.db.get('kv', 'smpFallback/${a.id}/${b.id}') as Map;
      final frame = row['reply'] as String;
      expect(frame, startsWith('A2.'));
      final card = a.core.me.card;
      final challenge = Uint8List.fromList([
        ...utf8.encode('Messenger/SMP/invite/A1/'),
        ...unb64url(ticket),
        ...digest.sha256.convert(card).bytes,
      ]);
      final older = await owner.signalProof(
        b.core.me.ik,
        challenge,
        b.core.me.tag,
        a.core.me.tag,
      );
      two.frames.add('A1.${b64url(older)}.${b64url(card)}');
      final parts = frame.split('.');
      final changed = unb64url(parts.last);
      changed[changed.length - 1] ^= 1;
      two.frames.add('A2.${parts[1]}.${b64url(changed)}');
      await pause(500);
      expect(b.core.mobile.joining(a.id), isTrue);
      expect(guest.accepted, 0);
      two.frames.add(frame);
      await waitFor(() => b.core.mobile.available(a.id), 5000);
      expect(guest.accepted, 1);
      expect(owner.issued, 1);
      expect(checkCard(a.core.me.card).bundle, a.core.own.bundle);
    },
  );

  test('a failed confirmation retries without a new join request', () async {
    final one = Mailbox()..rejectConfirmations = 1, two = Mailbox();
    final (a, b) = await invited(one, two);
    await b.core.addContactFromLink(await a.core.mobile.createInvite());
    await waitFor(() => one.confirmationAttempts == 1);
    expect(a.core.mobile.failed, isFalse);
    expect(b.core.mobile.joining(a.id), isTrue);
    await waitFor(() => b.core.mobile.available(a.id), 8500);
    expect(one.confirmationAttempts, 2);
    expect(two.joins, hasLength(1), reason: two.networks.toString());
    expect(b.core.mobile.joining(a.id), isFalse);
    final row = await a.core.db.get('kv', 'smpFallback/${a.id}/${b.id}');
    expect((row as Map)['replyPending'], isNull);
  });

  test('revocation while offline rejects even a valid queued join', () async {
    final one = Mailbox(), two = Mailbox();
    final (a, b) = await invited(one, two);
    final url = await a.core.mobile.createInvite();
    expect(a.core.mobile.pendingInvites, 1);
    path(a, 'none', 2);
    await waitFor(() => !one.running);
    await b.core.addContactFromLink(url);
    await waitFor(() => one.frames.isNotEmpty);
    expect(b.core.mobile.pendingInvites, 0);
    await b.core.mobile.revokeInvites();
    expect(b.core.mobile.joining(a.id), isTrue);
    await a.core.mobile.revokeInvites(ticket: 'other');
    expect(a.core.mobile.pendingInvites, 1);
    await a.core.mobile.revokeInvites();
    expect(a.core.mobile.pendingInvites, 0);
    expect(
      await a.core.db.keysByPrefix('kv', 'smpFallback/${a.id}/invites'),
      isEmpty,
    );
    path(a, 'wifi', 3);
    await waitFor(() => one.running);
    await pause(600);
    expect(a.core.contactOf(b.id), isNull);
    expect(one.confirmationAttempts, 0);
  });

  test(
    'an invitation survives restart and does not trust a forged handshake',
    () async {
      final raw = MemoryRawStore(), mesh = StableMesh();
      final a = Mailbox(), b = Mailbox();
      a.other = b;
      b.other = a;
      Core start() => Core(
        mesh: mesh,
        raw: raw,
        notifier: (_) {},
        mobileFactory: () async => a,
        torGateway: MailboxGateway(),
        timing: {...timing, 'smpPoll': 120, 'smpReview': 400},
      );
      final first = start();
      await first.init();
      await first.createProfile('Ana');
      final id = first.state.profile!.ripploId;
      void online(Core c) =>
          path(User(mesh, c, id, c.myInviteLink()), 'mobile', 4);
      online(first);
      await first.mobile.enable(localPolicy, invitation: true);
      final url = await first.mobile.createInvite();
      await first.close();
      final next = start();
      await next.init();
      addTearDown(next.close);
      online(next);
      await waitFor(() => a.running);
      final other = await phone('Dan', b);
      other.mesh.offline = mesh.offline = true;
      await other.core.mobile.enable(localPolicy, invitation: true);
      b.hold = true;
      await other.core.addContactFromLink(url);
      await waitFor(() => b.submissions.isNotEmpty);
      final pending =
          await other.core.db.get('kv', 'smpFallback/${other.id}/invites/1')
              as Map;
      final hello = pending['frame'] as String;
      a.frames.add('J1.${'A' * 43}.${hello.split('.').last}');
      await pause(500);
      expect(next.contactOf(other.id), isNull);
      expect(next.mobile.available(other.id), false);
      a.frames.add(hello);
      await waitFor(
        () =>
            next.mobile.available(other.id) && other.core.mobile.available(id),
        5000,
      );
      expect(next.contactOf(other.id)!.verification, 'none');
      expect(
        await next.db.keysByPrefix('kv', 'smpFallback/$id/invites'),
        isEmpty,
      );
    },
  );

  test('expired and disabled invitations cannot enroll contacts', () async {
    final a = await phone('Ana', Mailbox()), b = await phone('Dan', Mailbox());
    await a.core.mobile.enable(localPolicy, invitation: true);
    final url = await a.core.mobile.createInvite();
    await expectLater(
      b.core.addContactFromLink(url),
      throwsA(isA<RipploError>()),
    );
    expect(b.state.contacts, isEmpty);
    final orig = clock.now;
    try {
      clock.now = () => orig() + inviteLifetime.inMilliseconds + 10;
      expect(() => parseRemoteInvite(url), throwsA(isA<RipploError>()));
    } finally {
      clock.now = orig;
    }
    await a.core.mobile.disable();
    expect(
      await a.core.db.keysByPrefix('kv', 'smpFallback/${a.id}/invites'),
      isEmpty,
    );
  });

  test('upgrade keeps SimpleX opt-ins, exclusions and route data', () async {
    final raw = MemoryRawStore();
    final mesh = StableMesh();
    final client = Mailbox();
    Core makeCore() => Core(
      mesh: mesh,
      raw: raw,
      notifier: (_) {},
      mobileFactory: () async => client,
      torGateway: MailboxGateway(),
    );
    final old = makeCore();
    await old.init();
    await old.createProfile('Ana');
    expect(old.state.settings.autoUpdate, isFalse);
    await old.db.put('kv', 'settings', {'autoUpdate': true});
    final key = 'smpFallback/${old.state.profile!.ripploId}';
    await old.db.put('kv', key, {
      'all': false,
      'exceptions': ['selected'],
      'mqttBackup': true,
      'mqttExcluded': ['excluded'],
    });
    await old.db.put('kv', '$key/selected', {'contact': 3});
    await old.close();
    final current = makeCore();
    addTearDown(current.close);
    await current.init();
    expect(current.state.settings.autoUpdate, isFalse);
    await current.saveSettings({'autoUpdate': true});
    expect(current.state.settings.autoUpdate, isTrue);
    final saved = await current.db.get('kv', 'settings') as Map;
    expect(saved['githubUpdateOptIn'], true);
    await current.mobile.renewTerms(await current.mobile.policy());
    expect(current.mobile.selected('selected'), true);
    expect(current.mobile.selected('excluded'), false);
    expect(current.mobile.selected('stranger'), false);
    expect(await current.db.get('kv', key), {
      'all': false,
      'exceptions': ['selected'],
    });
    expect(await current.db.get('kv', '$key/selected'), {'contact': 3});
  });

  test('opening the local store neither accepts terms nor connects', () async {
    final rules = await client.prepare();
    expect(rules.providers, 'SimpleX Chat, Flux');
    expect(rules.requiredIds, [1, 2]);
    expect(local.calls, ['/u', '/_conditions', '/_operators']);
    expect(client.running, isFalse);
  });
  test('consent applies only to the terms and operators displayed', () async {
    final rules = await client.prepare();
    for (final stale in [
      (id: 1, text: rules.text, providers: rules.providers, requiredIds: [1, 2]),
      (id: 2, text: 'Old', providers: rules.providers, requiredIds: [1, 2]),
      (id: 2, text: rules.text, providers: 'Other', requiredIds: [1, 2]),
      (id: 2, text: rules.text, providers: rules.providers, requiredIds: <int>[]),
    ]) {
      await expectLater(client.accept(stale), throwsA(isA<SxException>()));
    }
    expect(local.calls.any((c) => c.startsWith('/_accept_conditions')), isFalse);
    await client.accept(rules);
    expect(local.calls.last, '/_accept_conditions 2 1,2');
  });
  test('unknown acceptance states never grant access', () async {
    local.acceptance = 'unknown';
    await expectLater(client.prepare(), throwsA(isA<SxException>()));
    expect(local.calls.any((c) => c.startsWith('/_accept_conditions')), isFalse);
    expect(client.running, isFalse);
  });

  test('standby selection respects current roles and disabled servers', () async {
    await client.create('Ana');
    Map server(int n, {bool enabled = true, bool deleted = false}) => {
      'preset': true,
      'server': 'smp://test@smp$n.simplex.im',
      'enabled': enabled,
      'deleted': deleted,
    };
    Map group(bool storage, List<Map> servers) => {
      'operator': {
        'enabled': true,
        'smpRoles': {'storage': storage},
      },
      'smpServers': servers,
    };
    final primary = server(8);
    local.groups = [
      group(true, [
        primary,
        server(4),
        server(5, enabled: false),
        server(9, enabled: false),
        server(10, deleted: true),
      ]),
      group(false, [server(11)]),
      group(true, [server(12)])..['operator']['enabled'] = false,
    ];
    expect(await client.relayHosts(), ['smp8.simplex.im']);
    primary['enabled'] = false;
    await expectLater(
      client.invite(host: 'smp8.simplex.im'),
      throwsA(isA<SxException>()),
    );
    expect(local.calls.where((c) => c.startsWith('/_servers 7 ')), isEmpty);
    local.groups.add({
      'operator': null,
      'smpServers': [
        {'enabled': true, 'preset': false, 'server': 'smp://test@custom.test'},
      ],
    });
    primary['enabled'] = true;
    expect(await client.relayHosts(), ['custom.test']);
    final original = jsonEncode(local.groups);
    local.rejectInvite = true;
    await expectLater(
      client.invite(host: 'custom.test'),
      throwsA(isA<SxException>()),
    );
    expect(jsonEncode(local.groups), original);
    expect(local.calls.where((c) => c.startsWith('/_servers 7 ')), hasLength(2));
  });

  test('oversized encrypted XFTP file never reaches native send', () async {
    final dir = await Directory.systemTemp.createTemp('sx-limit-');
    addTearDown(() => dir.delete(recursive: true));
    final chat = SimplexChat(local, filesFolder: dir.path)
      ..running = true
      ..filesReady = true;
    final name = '${'a' * 32}.mxf';
    final file = await File('${dir.path}/$name').open(mode: FileMode.write);
    try {
      await file.truncate(xftpWireSize(xftpLimit) + 1);
    } finally {
      await file.close();
    }
    await expectLater(chat.sendFile(1, name, 'X1.test'), throwsA(isA<SxException>()));
    expect(local.calls, isEmpty);
  });

  test('only one-time links with a valid plan can connect', () async {
    await client.create('Ana');
    for (final input in [
      'https://example.com',
      'simplex:/contact#data',
      'simplex:/invitation#hello\n/_stop',
      'simplex:/invitation#foo bar',
    ]) {
      await expectLater(client.join(input), throwsA(isA<SxException>()));
    }
    expect(local.calls.length, 1);
    local.known = true;
    await expectLater(
      client.join(_Local.invitation),
      throwsA(isA<SxException>()),
    );
    expect(local.calls.last, startsWith('/_connect plan'));
    local.known = false;
    await client.join('https://smp.example.org/i#short');
    expect(local.calls.last, '/_connect 7 incognito=on ${_Local.invitation}');
  });
  test('message text is encoded as JSON and cannot become commands', () async {
    const body = 'Bună 👋\n/_stop "șț"';
    await client.send(5, body);
    final data = jsonDecode(local.calls.single.split(' json ').last);
    expect(data.single['msgContent']['text'], body);
    expect(local.calls.single, isNot(contains('\n')));
    await expectLater(client.send(5, 'ț' * 6001), throwsA(isA<SxException>()));
    await expectLater(client.send(5, '\n' * 6001), throwsA(isA<SxException>()));
    await expectLater(client.send(5, 'a' * 12001), throwsA(isA<SxException>()));
    expect(local.calls.length, 1);
  });

  setUp(nodes.clear);
  test('SMP delivers after sender leaves with retired routes disabled', () async {
    final a = Mailbox(), b = Mailbox();
    a.other = b;
    b.other = a;
    await offline(a, b, legacy: false);
  });
  test(
    'Messenger receives offline text once and confirms only after saving',
    () async {
      final a = Mailbox(), b = Mailbox();
      a.other = b;
      b.other = a;
      await offline(a, b);
    },
  );
  test(
    'SMP is preferred on Wi-Fi and cellular, radio takes over on rejection',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      final mesh = a.mesh as StableMesh;
      mesh.emit('neighbor', {'node': 'radio', 'medium': 'lora', 'up': true});
      await waitFor(() => a.state.neighbors.any((n) => n.lora));
      mesh.vias.clear();
      mesh.sendHook = (_) async => mesh.vias.last == 'radio' ? null : 0;
      final priority = await a.core.sendText(b.id, 'prin SimpleX');
      await waitFor(() => priority.status == 'delivered');
      expect(priority['deliveryRoute'], 'smp');
      expect(mesh.vias, isEmpty);
      expect(y.frames, hasLength(1));
      x.reject = true;
      final first = await a.core.sendText(b.id, 'prin radio');
      await waitFor(() => first.status == 'delivered');
      expect(mesh.vias, containsAllInOrder([b.mesh.node, 'radio']));
      expect(y.frames, hasLength(1));
      mesh.vias.clear();
      x.reject = false;
      mesh.offline = true;
      path(a, 'mobile', 2);
      await waitFor(
        () =>
            a.core.internet.path.name == 'mobile' &&
            a.core.mobile.available(b.id),
      );
      final second = await a.core.sendText(b.id, 'prin date');
      await waitFor(() => second.status == 'delivered');
      expect(mesh.vias, isEmpty);
      expect(y.frames, hasLength(2));
    },
  );
  test('quota warnings are distinct from transport errors', () async {
    expect(await client.submission(7, 42), 'sndQuota');
  });

  test('128 pending SMP messages hold the next message locally', () async {
    expect(client.pendingLimit, 128);
    final x = Mailbox()..pendingLimit = client.pendingLimit;
    final y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.offline = b.mesh.offline = true;
    path(b, 'none', 2);
    await waitFor(() => !y.running);
    for (var i = 0; i < 128; i++) {
      final mid = 'pending-$i';
      a.state.outbox[mid] = Msg(a.state.map({
        'id': mid,
        'chatId': b.id,
        'from': 'me',
        'retryPaused': true,
        'undelivered': [b.id],
        'smpItems': {b.id: 0},
        'smpVia': {b.id: i.isEven ? 3 : 4},
      }));
    }
    final m = await a.core.sendText(b.id, 'mesaj în așteptare');
    await waitFor(() => m.waiting);
    expect(y.frames, isEmpty);
    expect(a.state.outbox.containsKey(m.id), isTrue);
    a.state.outbox.remove('pending-0');
    a.core.resendFor(b.id);
    await a.core.mobile.sync();
    expect(y.frames, isEmpty, reason: 'slot 128 is for receipt traffic');
    a.state.outbox.remove('pending-1');
    a.core.resendFor(b.id);
    await waitFor(() => y.frames.isNotEmpty);
    expect(y.frames, hasLength(1));
    expect(m.status, isNot('delivered'));
    a.state.outbox.removeWhere((k, _) => k.startsWith('pending-'));
  });

  test('Offline outbox drains automatically on cellular recovery', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.offline = b.mesh.offline = true;
    path(a, 'none', 2);
    a.mesh.emit('neighbor', {'node': b.mesh.node, 'up': false});
    await waitFor(() => !x.running && a.state.neighbors.isEmpty);
    final first = await a.core.sendText(b.id, 'unu');
    final second = await a.core.sendText(b.id, 'doi');
    await waitFor(() => first.waiting && second.waiting);
    expect(y.frames, isEmpty);
    path(a, 'mobile', 3);
    await waitFor(
      () => first.status == 'delivered' && second.status == 'delivered',
    );
    expect(y.frames, hasLength(2));
    expect(
      b.state.msgs(a.id)!.map((m) => m.text),
      containsAllInOrder(['unu', 'doi']),
    );
  });
  test(
    'Direct Wi-Fi to cellular transition reopens sockets on both phones and ignores stale callbacks',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.mesh.offline = b.mesh.offline = true;
      for (final u in [a, b]) {
        u.mesh.emit('networkRoute', {
          'kind': 'mobile',
          'generation': 2,
          'validated': false,
        });
      }
      await waitFor(
        () =>
            x.networks.last == 'cellular/false' &&
            y.networks.last == 'cellular/false',
      );
      final m = await a.core.sendText(b.id, 'în așteptare');
      await waitFor(() => m.waiting);
      expect(y.frames, isEmpty);
      for (final u in [a, b]) {
        u.mesh.emit('networkRoute', {
          'kind': 'mobile',
          'generation': 3,
          'validated': true,
        });
        path(u, 'none', 2);
      }
      await waitFor(() => m.status == 'delivered');
      for (final client in [x, y]) {
        expect(client.networks, [
          'wifi/true',
          'cellular/false',
          'cellular/true',
        ]);
        expect(client.reconnects, 1);
      }
      expect(y.frames, hasLength(1));
    },
  );
  test(
    'A slow shutdown cannot leave the new data connection stopped',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.mesh.offline = b.mesh.offline = true;
      x.stopDelay = 200;
      path(a, 'none', 2);
      await waitFor(() => x.networks.last == 'none/false');
      path(a, 'mobile', 3);
      await pause(350);
      expect(x.running, true);
      expect(x.networks.last, 'cellular/true');
      final m = await a.core.sendText(b.id, 'pe mobil');
      await waitFor(() => m.status == 'delivered');
    },
  );
  test(
    'A rejected native upload is retried and broker acceptance alone never delivers',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.mesh.offline = b.mesh.offline = true;
      path(b, 'none', 2);
      await waitFor(() => !y.running);
      x.failUpload = true;
      final m = await a.core.sendText(b.id, 'mesaj');
      await waitFor(() => m.awaitingRelay);
      expect(x.submissions[1], 'sndError');
      x.failUpload = false;
      await waitFor(() => y.frames.isNotEmpty, 2500);
      await waitFor(() => (m['smpItems'] as Map?)?[b.id] == 0);
      expect(m.status, isNot('delivered'));
      expect(y.frames, hasLength(1));
      path(b, 'mobile', 3);
      await waitFor(() => m.status == 'delivered');
      expect(y.frames, hasLength(1));
    },
  );
  test('a typed SMP rejection can recover despite failed reconnect', () async {
    final x = _Unavailable(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.offline = b.mesh.offline = true;
    path(b, 'none', 2);
    await waitFor(() => !y.running);
    x.failUpload = true;
    final m = await a.core.sendText(b.id, 'retry');
    await waitFor(() => m.awaitingRelay);
    x.submissions[1] = 'sndErrorNetwork';
    x.fail = true;
    x.failUpload = false;
    await waitFor(() => y.frames.isNotEmpty, 2500);
    expect(y.frames, hasLength(1));
    expect(m.status, isNot('delivered'));
    path(b, 'mobile', 3);
    await waitFor(() => m.status == 'delivered');
    expect(y.frames, hasLength(1));
  });
  test('SimpleX can be selected independently of other contacts', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    final third = await phone('Dan', Mailbox());
    await a.core.addContactFromLink(third.link);
    final relay = a.core.mobile;
    await relay.disable();
    await relay.enable(await relay.policy(), only: b.id);
    await waitFor(() => relay.available(b.id));
    expect(relay.selected(third.id), false);
    expect(relay.contactStatus(third.id), 'smpExcludedHint');
    await relay.select(third.id, true);
    await relay.select(b.id, false);
    expect(relay.available(b.id), false);
    expect(relay.selected(third.id), true);
    a.mesh.offline = b.mesh.offline = true;
    final queued = await a.core.sendText(b.id, 'în coadă');
    await waitFor(() => queued.waiting);
    expect(y.frames, isEmpty);
    await relay.select(b.id, true);
    await waitFor(() => queued.status == 'delivered');
    expect(queued['deliveryRoute'], 'smp');
    expect(y.frames, hasLength(1));
  });

  test(
    'mobile to Wi-Fi confirms a saved unread message even if first receipt upload fails',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      path(a, 'mobile', 2);
      a.mesh.offline = b.mesh.offline = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      }
      await waitFor(
        () =>
            a.core.mobile.available(b.id) &&
            a.state.neighbors.isEmpty &&
            b.state.neighbors.isEmpty,
      );
      y.failUpload = true;
      final m = await a.core.sendText(b.id, 'Fără deschiderea conversației');
      await waitFor(() => y.submissions.containsValue('sndError'));
      expect(m.status, isNot('delivered'));
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
      final key = 'smpReceipts/${b.id}/${a.id}/${m.id}';
      expect(await b.core.db.get('kv', key), true);
      b.mesh.emit('relayVisibility', {'background': true});
      y.failUpload = false;
      await waitFor(() => m.status == 'delivered', 4000);
      expect(
        b.state.chats.singleWhere((c) => c.id == a.id).unread,
        greaterThan(0),
      );
      expect(await b.core.db.get('kv', key), isNull);
      expect(b.state.msgs(a.id)!.where((v) => v.text == m.text), hasLength(1));
      expect(y.frames, hasLength(1));
    },
  );

  test(
    'Native activity wakes a background inbox before the maintenance tick',
    () async {
      final x = Mailbox(), y = Mailbox();
      final events = StreamController<void>.broadcast();
      x.other = y;
      y.other = x;
      y.activity = events.stream;
      y.notifications = events;
      final (a, b) = await pair(x, y);
      expect(events.hasListener, isTrue);
      a.mesh.offline = b.mesh.offline = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      }
      await waitFor(
        () => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty,
      );
      b.mesh.emit('relayVisibility', {'background': true});
      final m = await a.core.sendText(b.id, 'mesaj în fundal');
      await waitFor(() => m.status == 'delivered', 1400);
      expect(y.drainCount, 0);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
      await events.close();
      b.mesh.emit('relayVisibility', {'background': false});
      await waitFor(() => y.drainCount > 0);
      final next = await a.core.sendText(
        b.id,
        'primire după oprirea ascultătorului',
      );
      await waitFor(() => next.status == 'delivered');
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == next.text),
        hasLength(1),
      );
    },
  );

  test('Radio-only and opt-out release the SimpleX event listener', () async {
    final x = Mailbox(), y = Mailbox();
    final events = StreamController<void>.broadcast();
    x.other = y;
    y.other = x;
    y.activity = events.stream;
    final (a, b) = await pair(x, y);
    expect(events.hasListener, isTrue);
    b.mesh.emit('radioOnly', {'enabled': true});
    await waitFor(() => !events.hasListener && !y.running);
    b.mesh.emit('radioOnly', {'enabled': false});
    await waitFor(() => events.hasListener && b.core.mobile.available(a.id));
    await b.core.mobile.disable();
    expect(events.hasListener, isFalse);
    await events.close();
  });
  test(
    'SMP-only withdrawal waits for the offline peer to delete and acknowledge',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.mesh.offline = b.mesh.offline = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
        path(u, 'mobile', 2);
      }
      await waitFor(
        () => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty,
      );
      final m = await a.core.sendText(b.id, 'erase');
      await waitFor(() => m.status == 'delivered');
      final mid = '${a.id}.${m.id}';
      expect(await b.core.db.hasMsg(mid), true);
      path(b, 'none', 3);
      await waitFor(() => !y.running);
      final count = y.frames.length;
      await a.core.unsendMessage(b.id, m.id);
      await waitFor(() => y.frames.length > count, 2000);
      expect(a.core.unsends, hasLength(1));
      expect(await b.core.db.hasMsg(mid), true);
      path(b, 'mobile', 4);
      await waitFor(() => a.core.unsends.isEmpty, 5000);
      expect(await b.core.db.hasMsg(mid), false);
      await waitFor(() => b.state.msgs(a.id)?.any((m) => m.id == mid) == false);
      await pause(150);
      expect(await a.core.db.get('kv', 'unsends'), isEmpty);
    },
  );

  Future<(User, User)> cellular(Mailbox x, Mailbox y) async {
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.offline = b.mesh.offline = true;
    for (final (u, other) in [(a, b), (b, a)]) {
      u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
      path(u, 'mobile', 2);
    }
    await waitFor(
      () =>
          a.state.neighbors.isEmpty &&
          b.state.neighbors.isEmpty &&
          a.core.mobile.available(b.id) &&
          b.core.mobile.available(a.id),
    );
    return (a, b);
  }

  test('212 contact monitor separates an active route, peer evidence and offline state', () async {
    final (a, b) = await cellular(Mailbox(), Mailbox());
    final relay = a.core.mobile;
    expect(relay.monitorRoute(b.id), anyOf('connected', 'smpUnknown208'));
    final count = a.state.outbox.length;
    expect(await relay.checkTransport(), anyOf('checked', 'busy', 'pending'));
    expect(a.state.outbox.length, count);
    path(a, 'none', 9);
    await waitFor(() => relay.offline);
    expect(relay.monitorRoute(b.id), 'rtcOffline');
    expect(await relay.checkTransport(), 'skipped');
  });

  test('211 delivery diagnostics separate network loss from peer proof', () async {
    final (a, b) = await cellular(Mailbox(), Mailbox());
    expect(a.core.mobile.deliveryReport(), contains('path211='));
    path(a, 'none', 7);
    await waitFor(() => a.core.mobile.offline);
    expect(a.core.mobile.deliveryStage, 'network');
    final m = await a.core.sendText(b.id, 'resume 211');
    path(a, 'mobile', 8);
    await waitFor(() => m.status == 'delivered', 12000);
    expect(a.core.mobile.deliveryStage, isNot('network'));
    expect(b.state.msgs(a.id)!.where((r) => r.text == m.text), hasLength(1));
  });

  test('210 batched mobile reads clear all pending IDs without duplicate text', () async {
    final (a, b) = await cellular(Mailbox(), Mailbox());
    for (final u in [a, b]) {
      await u.core.saveSettings({'readReceipts': true});
    }
    final items = <Msg>[];
    for (var i = 0; i < 3; i++) {
      items.add(await a.core.sendText(b.id, 'batch $i'));
    }
    await waitFor(() => items.every((m) => m.status == 'delivered'), 10000);
    for (final m in items) {
      b.core.markRead(a.id, visibleIds: {'${a.id}.${m.id}'});
    }
    await waitFor(() => items.every((m) => m['readByPeer'] == true) &&
        b.core.chatOf(a.id)!['pendingReads'] == null, 10000);
    for (final m in items) {
      expect(b.state.msgs(a.id)!.where((r) => r.text == m.text), hasLength(1));
    }
  });

  test('213 209 reciprocal manual check uses Tor without adding chat entries', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    await a.core.setVerified(b.id, 'manual');
    await b.core.setVerified(a.id, 'manual');
    final mobile = a.core.mobile;
    final count = a.state.msgs(b.id)!.length;
    expect(mobile.confirmedRecently(b.id), false);
    expect(await mobile.diagnoseAndRepair(b.id), 'd209Confirmed');
    expect(mobile.confirmedRecently(b.id), true);
    expect(mobile.probeMs(b.id), inInclusiveRange(0, 23999));
    expect(await mobile.diagnoseAndRepair(b.id), 'd209Cooldown');
    expect(mobile.deliveryReport(), isNot(contains(b.id)));
    expect(x.proxy, 9150);
    expect(a.state.msgs(b.id), hasLength(count));
    expect(a.state.call, isNull);
    path(a, 'wifi', 3);
    await waitFor(() => a.core.internet.generation == 3);
    expect(mobile.confirmedRecently(b.id), false);
    expect(mobile.probeMs(b.id), isNull);
  });

  test('212 a single SMP lane recovers a lost peer proof without adding messages', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    await a.core.setVerified(b.id, 'manual');
    await b.core.setVerified(a.id, 'manual');
    final count = a.state.msgs(b.id)!.length;
    final baseline = y.submissions.length;
    y.hold = true;
    final check = a.core.mobile.diagnoseAndRepair(b.id);
    await waitFor(() => y.submissions.length > baseline, 6000);
    expect(a.core.mobile.confirmedRecently(b.id), false);
    y.hold = false;
    expect(await check, 'd209Confirmed');
    expect(a.state.msgs(b.id), hasLength(count));
    expect(y.submissions.length, baseline + 2);
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('209 stale reply cannot confirm another network or an offline peer', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    await a.core.setVerified(b.id, 'manual');
    await b.core.setVerified(a.id, 'manual');
    final relay = a.core.mobile;
    y.hold = true;
    final before = y.submissions.length;
    final check = relay.diagnoseAndRepair(b.id);
    await waitFor(() => y.submissions.length > before, 6000);
    expect(await relay.diagnoseAndRepair(b.id), 'd209Waiting');
    path(a, 'none', 3);
    await waitFor(() => relay.offline);
    expect(await check, 'd209Changed');
    expect(await relay.diagnoseAndRepair(b.id), 'd209Blocked');
    expect(relay.confirmedRecently(b.id), false);
    expect(relay.proofStatus(b.id), 'd209Unknown');
  });

  test('209 a delivery receipt confirms a peer and disabled SMP stays off', () async {
    final (a, b) = await cellular(Mailbox(), Mailbox());
    final relay = a.core.mobile;
    final m = await a.core.sendText(b.id, 'receipt 209');
    await waitFor(() => m.status == 'delivered');
    expect(relay.confirmedRecently(b.id), true);
    expect(relay.queuedFor(b.id), 0);
    await relay.disable();
    expect(await relay.diagnoseAndRepair(b.id), 'd209Blocked');
    expect(relay.enabled, false);
    expect(relay.confirmedRecently(b.id), false);
  });

  test('a stalled SimpleX status cannot starve the next upload', () async {
    final x = _SlowReview(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    a.core.timing.addAll({'smpHandoff': 5000, 'smpRetry': 120000});
    x.hold = true;
    try {
      final first = await a.core.sendText(b.id, 'first');
      await waitFor(() => first.awaitingRelay);
      final second = await a.core.sendText(b.id, 'second');
      await waitFor(() => (second['smpItems'] as Map?)?[b.id] == 0, 4200);
      expect(first.status, isNot('delivered'));
      expect(a.core.mobile.pendingReason(b.id, second), 'receipt213');
      expect(x.submissions, hasLength(2));
    } finally {
      x.blocked.complete('sndSent');
    }
  });

  test(
    'handover saves an already opened packet before its ratchet key is gone',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final mesh = _SwitchingMesh();
      final a = await phone('Ana', x), b = await phone('Dan', y, device: mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      x.linked = y.linked = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        await u.core.db.put('kv', 'smpFallback/${u.id}/${peer.id}', {
          'conn': 1,
        });
        await u.core.mobile.enable(localPolicy);
      }
      await waitFor(() => b.core.mobile.available(a.id));
      mesh.afterOpen = () async {
        path(b, 'none', 2);
        await waitFor(() => !y.running);
      };
      final m = await a.core.sendText(b.id, 'receive once');
      await waitFor(() => !y.running);
      await b.core.queue;
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(m.status, isNot('delivered'));
      path(b, 'mobile', 3);
      await waitFor(() => m.status == 'delivered', 2200);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
    },
  );

  test(
    'handover rechecks a single stranded upload without waiting two minutes',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      a.core.timing.addAll({
        'smpHandoff': 240,
        'smpRetry': 120000,
        'smpReview': 15000,
      });
      x.stalled = true;
      final m = await a.core.sendText(b.id, 'stranded');
      await waitFor(() => m.awaitingRelay);
      x.stalled = false;
      path(a, 'wifi', 3);
      await waitFor(() => m.status == 'delivered', 2600);
      expect(y.frames, hasLength(1));
      expect(await a.core.db.isQueued(m.id), false);
    },
  );

  test(
    'handover throttles repeated failed native rebinds and wakes on new route',
    () async {
      final x = _Unavailable(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.mesh.offline = b.mesh.offline = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      }
      await waitFor(
        () => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty,
      );
      final start = x.attempts;
      x.fail = true;
      path(a, 'wifi', 3);
      await waitFor(() => a.core.mobile.failed);
      final m = await a.core.sendText(b.id, 'backoff');
      await pause(950);
      expect(x.attempts - start, inInclusiveRange(1, 2));
      expect(m.status, isNot('delivered'));
      x.fail = false;
      path(a, 'mobile', 4);
      await waitFor(() => m.status == 'delivered', 2200);
      expect(y.frames, hasLength(1));
    },
  );

  test(
    'route bursts report every generation but bound native resets',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.core.timing['smpRebindGap'] = 900;
      for (var i = 2; i < 22; i++) {
        path(a, i.isEven ? 'mobile' : 'wifi', i);
        await waitFor(
          () =>
              a.core.internet.generation == i && a.core.mobile.available(b.id),
        );
      }
      expect(x.networks.length, greaterThanOrEqualTo(21));
      expect(x.reconnects, 1);
      await waitFor(() => x.reconnects == 2, 2000);
      expect(x.networks.last, 'wifi/true');
      await pause(250);
      expect(x.reconnects, 2);
    },
  );

  test('229 a stored receipt on a reply drains a legacy full SMP queue', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    y.hold = true;
    a.core.timing['smpReceiptCheck'] = 120000;
    final original = await a.core.sendText(b.id, 'mesaj cu confirmare pierdută');
    await waitFor(() => (original['smpItems'] as Map?)?[b.id] == 0 &&
        y.submissions.isNotEmpty && b.state.msgs(a.id)!.any((m) => m.text == original.text));
    x.pendingLimit = 128;
    for (var i = 1; i < 128; i++) {
      final mid = 'old-$i';
      a.state.outbox[mid] = Msg(a.state.map({
        'id': mid, 'chatId': b.id, 'from': 'me', 'retryPaused': true,
        'undelivered': [b.id], 'smpItems': {b.id: 0}, 'smpVia': {b.id: 3},
      }));
    }
    try {
      expect(a.state.outbox.length, 128);
      expect(original.status, isNot('delivered'));
      final sent = x.submissions.length;
      y.hold = false;
      final reply = await b.core.sendText(a.id, 'răspuns');
      await waitFor(() => original.status == 'delivered' && reply.status == 'delivered', 9000);
      expect(a.core.mobile.recoveredReceipts, 1);
      expect(original['readByPeer'], isNot(true));
      expect(a.state.outbox.length, 127);
      expect(x.submissions.length - sent, 1, reason: 'only the ACK for the reply');
      expect(b.state.msgs(a.id)!.where((m) => m.text == original.text), hasLength(1));
      expect(await a.core.db.isQueued(original.id), isFalse);
    } finally {
      a.state.outbox.removeWhere((k, _) => k.startsWith('old-'));
    }
  });

  test('229 a reply without evidence of storage never confirms a lost upload', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    a.core.timing['smpReceiptCheck'] = 120000;
    x.hold = true;
    final missed = await a.core.sendText(b.id, 'fără dovadă');
    await waitFor(() => (missed['smpItems'] as Map?)?[b.id] == 0);
    x.hold = false;
    final reply = await b.core.sendText(a.id, 'alt mesaj');
    await waitFor(() => reply.status == 'delivered');
    expect(missed.status, isNot('delivered'));
    expect(a.core.mobile.recoveredReceipts, 0);
    expect(await a.core.db.isQueued(missed.id), isTrue);
  });

  test('229 exhausted probes wait for authenticated activity without replaying text', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    y.hold = true;
    a.core.timing['smpReceiptCheck'] = 3000;
    final original = await a.core.sendText(b.id, 'recuperare după cinci probe');
    await waitFor(() => (original['smpItems'] as Map?)?[b.id] == 0 &&
        y.submissions.isNotEmpty);
    final previous = clock.now;
    var advance = 0;
    try {
      clock.now = () => previous() + advance;
      for (final delta in [6000, 9000, 15000, 125000, 605000]) {
        final count = y.submissions.length;
        advance += delta;
        await a.core.mobile.sync();
        await waitFor(() => y.submissions.length > count, 6500);
      }
      expect(a.core.mobile.deliveryReport(), contains('proofChecks=5'));
      expect(original.status, isNot('delivered'));
      advance += 610000;
      await a.core.mobile.sync();
      expect(a.core.mobile.deliveryReport(), contains('proofChecks=5'));
      y.hold = false;
      // A long reply has no piggybacked receipt. New authenticated
      // activity permits one final proof without a repair challenge.
      await b.core.sendText(a.id, 'z' * 600);
      await waitFor(() => original.status == 'delivered', 9000);
      expect(a.core.mobile.deliveryReport(), contains('proofChecks=6'));
      expect(a.core.mobile.recoveredReceipts, 0);
      expect(b.state.msgs(a.id)!.where((row) => row.text == original.text), hasLength(1));
    } finally {
      clock.now = previous;
    }
  });

  test('230 old confirmed SMP upload waits in silence then verifies on peer contact', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    y.hold = true;
    a.core.timing['smpReceiptCheck'] = 120000;
    final original = await a.core.sendText(b.id, 'confirmare veche pierdută');
    await waitFor(() => (original['smpItems'] as Map?)?[b.id] == 0 &&
        y.submissions.isNotEmpty);
    (original['smpAt'] as Map)[b.id] = clock.now() - 7200000;
    await a.core.persistMsg(original);
    final sent = x.submissions.length;
    expect(a.core.mobile.pending(original, b.id), isTrue);
    expect(a.core.mobile.pendingReason(b.id, original), 'lateProof230');
    a.core.resendFor(b.id);
    await a.core.mobile.sync();
    await pause(550);
    expect(x.submissions.length, sent);
    expect(original.status, isNot('delivered'));
    y.hold = false;
    await b.core.sendText(a.id, 'm' * 600);
    await waitFor(() => original.status == 'delivered', 9000);
    expect(a.core.mobile.deliveryReport(), contains('proofChecks=1'));
    expect(a.core.mobile.recoveredReceipts, 0);
    expect(original['readByPeer'], isNot(true));
    expect(b.state.msgs(a.id)!.where((m) => m.text == original.text), hasLength(1));
    expect(await a.core.db.isQueued(original.id), isFalse);
  });

  test('230 explicit retry repairs a genuinely missing old upload after a challenge', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    x.hold = true;
    a.core.timing['smpReceiptCheck'] = 120000;
    final original = await a.core.sendText(b.id, 'nu a ajuns la destinatar');
    await waitFor(() => (original['smpItems'] as Map?)?[b.id] == 0);
    (original['smpAt'] as Map)[b.id] = clock.now() - 7200000;
    await a.core.persistMsg(original);
    final sent = x.submissions.length;
    x.hold = false;
    await a.core.retry(original.id);
    await waitFor(() => original.status == 'delivered', 10000);
    expect(a.core.mobile.deliveryReport(), contains('proofChecks=1'));
    expect(x.submissions.length - sent, 2, reason: 'one challenge and one requested repair');
    expect(b.state.msgs(a.id)!.where((m) => m.text == original.text), hasLength(1));
    expect(await a.core.db.isQueued(original.id), isFalse);
  });

  test('230 repeated manual checks never replay old text on silence', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    x.hold = true;
    a.core.timing['smpReceiptCheck'] = 120000;
    final original = await a.core.sendText(b.id, 'răspuns întârziat');
    await waitFor(() => (original['smpItems'] as Map?)?[b.id] == 0);
    (original['smpAt'] as Map)[b.id] = clock.now() - 7200000;
    await a.core.persistMsg(original);
    final sent = x.submissions.length;
    await a.core.retry(original.id);
    await waitFor(() => x.submissions.length > sent);
    for (var n = 0; n < 3; n++) {
      await a.core.retry(original.id);
      await a.core.mobile.sync();
    }
    expect(x.submissions.length - sent, 1);
    expect(a.core.mobile.deliveryReport(), contains('proofChecks=1'));
    expect(await a.core.db.isQueued(original.id), isTrue);
    expect(original.status, isNot('delivered'));
    expect(b.state.msgs(a.id)?.any((m) => m.text == original.text), isNot(true));
  });

  test('230 an old delivery check waits for capacity and never consumes a data slot', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    y.hold = true;
    a.core.timing['smpReceiptCheck'] = 120000;
    final original = await a.core.sendText(b.id, 'limită SMP');
    await waitFor(() => (original['smpItems'] as Map?)?[b.id] == 0 &&
        y.submissions.isNotEmpty);
    (original['smpAt'] as Map)[b.id] = clock.now() - 7200000;
    await a.core.persistMsg(original);
    final sent = x.submissions.length;
    x.pendingLimit = 1;
    await a.core.retry(original.id);
    expect(a.core.mobile.receiptDeferrals, greaterThan(0));
    expect(a.core.mobile.deliveryReport(), contains('proofChecks=0'));
    expect(x.submissions.length, sent);
    expect(await a.core.db.isQueued(original.id), isTrue);
    x.pendingLimit = 128;
    y.hold = false;
    final previous = clock.now;
    try {
      clock.now = () => previous() + 20000;
      await a.core.retry(original.id);
      await waitFor(() => original.status == 'delivered', 9000);
      expect(x.submissions.length - sent, 1);
      expect(a.core.mobile.deliveryReport(), contains('proofChecks=1'));
    } finally {
      clock.now = previous;
    }
  });

  test('229 delayed diagnostics filter private rows and never transmit', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    path(a, 'none', 3);
    await waitFor(() => a.core.mobile.offline);
    final m = await a.core.sendText(b.id, 'private queued diagnostic');
    await waitFor(() => m.waiting);
    final sent = x.submissions.length;
    expect(a.core.mobile.delayedMessages, isEmpty);
    m['ts'] = clock.now() - 31000;
    expect(a.core.mobile.delayedMessages, {'rtcOffline': 1});
    final report = a.core.mobile.deliveryReport();
    expect(report, contains('delayed30s=1'));
    expect(report, contains('delayReason.rtcOffline=1'));
    expect(report, contains('routeRecoverySamples='));
    expect(report, isNot(contains(m.text!)));
    expect(report, isNot(contains(b.id)));
    a.state.lockedCall = true;
    expect(a.core.mobile.delayedMessages, isEmpty);
    expect(a.core.mobile.deliveryReport(), isNot(contains('delayReason.rtcOffline')));
    a.state.lockedCall = false;
    expect(x.submissions.length, sent);
  });

  test('the last SMP slot carries proof, even with both queues occupied', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    x.hold = y.hold = true;
    x.pendingLimit = y.pendingLimit = 2;
    a.core.timing['smpReceiptCheck'] = b.core.timing['smpReceiptCheck'] = 250;
    final first = await a.core.sendText(b.id, 'mesaj A');
    final second = await b.core.sendText(a.id, 'mesaj B');
    await waitFor(() => (first['smpItems'] as Map?)?[b.id] == 0 &&
        (second['smpItems'] as Map?)?[a.id] == 0);
    expect(a.core.mobile.oldestWaitingSeconds, greaterThanOrEqualTo(0));
    expect(a.core.mobile.deliveryReport(), isNot(contains('mesaj A')));
    await waitFor(() => !a.core.mobile.deliveryReport().contains('proofChecks=0') &&
        !b.core.mobile.deliveryReport().contains('proofChecks=0'), 6500);
    // A control handoff alone cannot mark either missing message delivered.
    expect(first.status, isNot('delivered'));
    expect(second.status, isNot('delivered'));
  });

  test('a proven missing message can be repaired in the reserved slot', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    x.pendingLimit = 2;
    x.hold = true;
    a.core.timing['smpReceiptCheck'] = 450;
    final m = await a.core.sendText(b.id, 'recuperare autorizată');
    await waitFor(() => (m['smpItems'] as Map?)?[b.id] == 0);
    expect(y.frames, isEmpty);
    x.hold = false;
    await waitFor(() => m.status == 'delivered', 12000);
    expect(b.state.msgs(a.id)!.where((row) => row.text == m.text), hasLength(1));
    expect(await a.core.db.isQueued(m.id), isFalse);
  });

  test('a full local SMP queue preserves receipt checks until it drains', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    y.hold = true;
    a.core.timing['smpReceiptCheck'] = 250;
    final m = await a.core.sendText(b.id, 'confirmare după eliberarea cozii');
    await waitFor(() => (m['smpItems'] as Map?)?[b.id] == 0);
    // The original upload alone fills the local quota. Advance past five
    // separate probe deadlines while keeping the message inside its window.
    x.pendingLimit = 1;
    final previous = clock.now;
    var advance = 0;
    try {
      clock.now = () => previous() + advance;
      for (var i = 0; i < 5; i++) {
        advance += 4000;
        await a.core.mobile.sync();
      }
      expect(a.core.mobile.deliveryReport(), contains('proofChecks=0'));
      expect(a.core.mobile.receiptDeferrals, greaterThan(0));
      expect(y.frames, hasLength(1));
      expect(m.status, isNot('delivered'));
      y.hold = false;
      x.pendingLimit = 128;
      advance += 4000;
      await a.core.mobile.sync();
      await waitFor(() => m.status == 'delivered', 5500);
      expect(a.core.mobile.deliveryReport(), isNot(contains('proofChecks=0')));
      expect(b.state.msgs(a.id)!.where((row) => row.text == m.text), hasLength(1));
    } finally {
      clock.now = previous;
    }
  });

  test(
    'clock rollback rechecks a submitted message without replaying text',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      a.core.timing['smpReceiptCheck'] = 550;
      y.hold = true;
      final m = await a.core.sendText(b.id, 'clock rollback');
      await waitFor(
        () =>
            y.submissions.containsValue('sndSent') &&
            (m['smpItems'] as Map?)?[b.id] == 0,
      );
      expect(m.status, isNot('delivered'));
      y.hold = false;
      final previous = clock.now;
      try {
        clock.now = () => previous() - 3600000;
        expect(a.core.mobile.pending(m, b.id), isTrue);
        await waitFor(() => m.status == 'delivered', 4500);
        expect(y.frames, hasLength(2));
        expect(
          b.state.msgs(a.id)!.where((row) => row.text == m.text),
          hasLength(1),
        );
        expect(await a.core.db.isQueued(m.id), isFalse);
      } finally {
        clock.now = previous;
      }
    },
  );

  for (final saved in [true, false]) {
    test(
      'direct receipt requires a saved SMP message (saved=$saved)',
      () async {
        final x = Mailbox(), y = Mailbox();
        final (a, b) = await cellular(x, y);
        x.hold = !saved;
        y.hold = true;
        final m = await a.core.sendText(b.id, 'confirmare prin Wi-Fi');
        await waitFor(() => m.relaySubmitted);
        if (saved) await waitFor(() => y.submissions.isNotEmpty);
        expect(m.status, isNot('delivered'));
        a.mesh.offline = b.mesh.offline = false;
        connect(a.mesh, b.mesh);
        await waitFor(
          () => a.state.neighbors.isNotEmpty && b.state.neighbors.isNotEmpty,
        );
        if (saved) {
          await waitFor(() => m.status == 'delivered', 6500);
          expect(m['deliveryRoute'], 'smp');
          expect(
            b.state.msgs(a.id)!.where((e) => e.text == m.text),
            hasLength(1),
          );
          expect(m['smpAt'], isNull);
        } else {
          await pause(2500);
          expect(m.status, isNot('delivered'));
          expect(m.relaySubmitted, isTrue);
        }
        expect(x.submissions, hasLength(1));
      },
    );
  }

  test(
    'a lost uploaded receipt is recovered without sending the text twice',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      a.core.timing['smpReceiptCheck'] = 1200;
      y.hold = true;
      final m = await a.core.sendText(b.id, 'Recepție confirmată');
      await waitFor(() => y.submissions.containsValue('sndSent'));
      expect(m.status, isNot('delivered'));
      y.hold = false;
      await waitFor(() => m.status == 'delivered', 5000);
      expect(y.frames.length, 2);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
      expect(
        b.state.chats.singleWhere((c) => c.id == a.id).unread,
        greaterThan(0),
      );
    },
  );

  test(
    'SMP location and verified XFTP use independent visible receipts',
    () async {
      final (a, b) = await cellular(Mailbox(), Mailbox());
      for (final u in [a, b]) {
        await u.core.saveSettings({'readReceipts': true});
      }
      final pin = await a.core.sendText(b.id, 'geo:45.12345,26.12345');
      await waitFor(() => pin.status == 'delivered');
      final key = 'a' * 32;
      final att = {
        'kind': 'file',
        'name': 'sample.pdf',
        'size': 128,
        'mime': 'application/octet-stream',
      };
      final doc = a.core.addMsg({
        'id': key,
        'chatId': b.id,
        'from': 'me',
        'ts': clock.now(),
        'deliveryRoute': 'xftp',
        'status': 'xftpSent',
        'total': 1,
        'delivered': 0,
        'undelivered': [b.id],
        'askRead': true,
        'att': att,
      });
      await b.core.receive({
        'id': '${a.id}.$key',
        'chatId': a.id,
        'from': a.id,
        'deliveryRoute': 'xftp',
        'askRead': true,
        'att': att,
      }, 'sample.pdf');
      final file = b.state
          .msgs(a.id)!
          .firstWhere((m) => m.id == '${a.id}.$key');
      b.core.markRead(a.id, visibleIds: {'${a.id}.${pin.id}', file.id});
      await waitFor(() => pin['readByPeer'] == true, 5000);
      expect(doc['readByPeer'], isNull);
      expect(b.core.chatOf(a.id)!['unseenIds'], contains(key));
      file['xfSaved'] = true;
      file['xfReceiptPending'] = true;
      b.core.markRead(a.id, visibleIds: {file.id});
      expect(b.core.chatOf(a.id)!['unseenIds'], contains(key));
      file.remove('xfReceiptPending');
      b.core.markRead(a.id, visibleIds: {file.id});
      await waitFor(() => doc['readByPeer'] == true, 5000);
      expect(doc.status, 'delivered');
    },
  );

  test(
    'read receipts use SMP, persist and never duplicate chat text',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      for (final who in [a, b]) {
        await who.core.saveSettings({'readReceipts': true});
      }
      final m = await a.core.sendText(b.id, 'Salut online');
      await waitFor(() => m.status == 'delivered');
      expect(m['readByPeer'], isNull);
      await waitFor(() => b.core.chatOf(a.id)!.unread > 0);
      b.core.markRead(a.id);
      await waitFor(() => m['readByPeer'] == true, 5000);
      expect(m.status, 'delivered');
      await a.core.db.waitForMessage(m.id);
      final row = await a.core.db.get('messages', m.id) as Map;
      expect(row['readByPeer'], true);
      expect(b.state.msgs(a.id)!.where((r) => r.text == m.text), hasLength(1));
      expect(await a.core.db.isQueued(m.id), isFalse);
    },
  );

  test(
    'a lost SMP receipt check is retried without sending the original text again',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      a.core.timing['smpReceiptCheck'] = 450;
      y.hold = true;
      final m = await a.core.sendText(b.id, 'Text unic');
      await waitFor(() => y.submissions.containsValue('sndSent'));
      // The first acknowledgement and the first check are both lost.
      x.hold = true;
      await waitFor(() => x.submissions.length >= 2);
      expect(m.status, isNot('delivered'));
      y.hold = x.hold = false;
      await waitFor(() => m.status == 'delivered', 4500);
      expect(y.frames, hasLength(2));
      expect(b.state.msgs(a.id)!.where((r) => r.text == m.text), hasLength(1));
      expect(await a.core.db.isQueued(m.id), isFalse);
    },
  );

  for (final failure in ['reject', 'stall']) {
    test('SimpleX $failure preserves the outbox until recovery', () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      x.reject = failure == 'reject';
      x.stalled = failure == 'stall';
      final m = await a.core.sendText(b.id, 'mesaj în așteptare');
      await waitFor(() => m.waiting || m.awaitingRelay);
      await pause(500);
      expect(await a.core.db.isQueued(m.id), true);
      expect(y.frames, isEmpty);
      x.reject = x.stalled = false;
      await waitFor(() => m.status == 'delivered', 15000);
      expect(m['deliveryRoute'], 'smp');
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
    });
  }

  test('213 expired receipts no longer schedule background checks', () {
    expect(MobileFallback.receiptWindow(100, 99), isFalse);
    expect(MobileFallback.receiptWindow(100, 3600099), isTrue);
    expect(MobileFallback.receiptWindow(100, 3600100), isFalse);
  });

  test('213 suspended primary sends on active standby first', () async {
      final x = DualMailbox(), y = DualMailbox();
      x.suspendPrimary = true;
      x.other = y;
      y.other = x;
      final a = await phone('Ana', x), b = await phone('Ion', y);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      x.linked = y.linked = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        final key = 'smpFallback/${u.id}/${peer.id}';
        await u.core.db.put('kv', key, {'conn': 1});
        await u.core.db.put('kv', '$key/spares', {'other.local': 2});
        await u.core.db.put('kv', '$key/2', {'conn': 2});
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(() => u.core.mobile.routeCount(peer.id) == 2);
      }
      await waitFor(() => a.core.mobile.suspended == 1);
      final m = await a.core.sendText(b.id, 'healthy standby');
      await waitFor(() => m.status == 'delivered', 9000);
      expect(y.frames, isEmpty);
      expect(y.spare, isNotEmpty);
      expect(a.core.mobile.routeCount(b.id), 2);
  });

  test('209 silent primary repairs missing text via authenticated standby', () async {
      final x = DualMailbox(), y = DualMailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ana', x), b = await phone('Ion', y);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      x.linked = y.linked = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        final key = 'smpFallback/${u.id}/${peer.id}';
        await u.core.db.put('kv', key, {'conn': 1});
        await u.core.db.put('kv', '$key/spares', {'other.local': 2});
        await u.core.db.put('kv', '$key/2', {'conn': 2});
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(() => u.core.mobile.routeCount(peer.id) == 2);
      }
      x.hold = true;
      a.core.timing['smpReceiptCheck'] = 250;
      final m = await a.core.sendText(b.id, 'standby 209');
      await waitFor(() => m.status == 'delivered', 9000);
      expect(y.frames, isEmpty);
      expect(y.spare.length, greaterThanOrEqualTo(2));
      expect(b.state.msgs(a.id)!.where((row) => row.text == m.text), hasLength(1));
      expect(a.core.mobile.confirmedRecently(b.id), true);
  });

  test(
    'an alternate SMP route returns only the confirmation for a saved reaction',
    () async {
      final x = DualMailbox(), y = DualMailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ana', x), b = await phone('Ion', y);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      x.linked = y.linked = true;
      for (final (u, peer) in [(a, b), (b, a)]) {
        final key = 'smpFallback/${u.id}/${peer.id}';
        await u.core.db.put('kv', key, {'conn': 1});
        await u.core.db.put('kv', '$key/spares', {'other.local': 2});
        await u.core.db.put('kv', '$key/2', {'conn': 2});
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(() => u.core.mobile.routeCount(peer.id) == 2);
      }
      y.hold = true;
      a.core.timing['smpReceiptCheck'] = 250;
      final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id);
      final old = await a.core.react(b.id, target.id, '😂');
      await waitFor(() => old.status == 'delivered', 5000);
      expect(y.frames, hasLength(1));
      expect(y.spare, hasLength(1));
      expect(x.spare, hasLength(1));
      expect(
        b.state.msgs(a.id)!.where((m) => m['reaction'] != null),
        hasLength(1),
      );
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'a missed foreground event still confirms saved messages without opening chat',
    () async {
      final x = Mailbox(), y = Mailbox();
      final events = StreamController<void>.broadcast();
      addTearDown(events.close);
      y.activity = events.stream;
      final (a, b) = await cellular(x, y);
      await waitFor(() => events.hasListener);
      b.core.timing['smpReview'] = 60000;
      await pause(250);
      final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id);
      final message = await a.core.sendText(b.id, '😜');
      final reaction = await a.core.react(b.id, target.id, '👍');
      await waitFor(() => y.frames.length == 2);
      // Deliberately omit the native inbox wakeup.
      await waitFor(
        () => message.status == 'delivered' && reaction.status == 'delivered',
        4500,
      );
      expect(y.drainCount, 0);
      expect(await b.core.db.hasMsg('${a.id}.${message.id}'), isTrue);
      expect(await b.core.db.hasMsg('${a.id}.${reaction.id}'), isTrue);
      expect(message['readByPeer'], isNot(true));
      expect(y.frames, hasLength(2));
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'a short return to the foreground checks the inbox without a native event',
    () async {
      final x = Mailbox(), y = Mailbox();
      final events = StreamController<void>.broadcast();
      addTearDown(events.close);
      y.activity = events.stream;
      final (a, b) = await cellular(x, y);
      b.core.timing['smpReview'] = 60000;
      b.mesh.emit('relayVisibility', {'background': true});
      await pause(250);
      final message = await a.core.sendText(b.id, 'în aplicație');
      await waitFor(() => y.frames.isNotEmpty);
      b.mesh.emit('relayVisibility', {'background': false, 'awayMs': 1000});
      await waitFor(() => message.status == 'delivered', 900);
      expect(message['readByPeer'], isNot(true));
      expect(await b.core.db.hasMsg('${a.id}.${message.id}'), isTrue);
    },
  );

  test(
    'a handover recovers a receipt after three lost checks with no text replay',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      a.core.timing['smpReceiptCheck'] = 120;
      y.hold = true;
      final sent = await a.core.sendText(b.id, 'verificare după reconectare');
      await waitFor(() => y.submissions.length >= 4, 8500);
      expect(sent.relaySubmitted, isTrue);
      expect(sent.status, isNot('delivered'));
      y.hold = false;
      path(a, 'wifi', 3);
      await waitFor(() => sent.status == 'delivered', 4000);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == sent.text),
        hasLength(1),
      );
      expect(await a.core.db.isQueued(sent.id), isFalse);
      expect(sent['readByPeer'], isNot(true));
    },
  );

  test('SMP retries only the final reaction after a failed upload', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id).id;
    x.reject = true;
    final old = await a.core.react(b.id, target, '👍');
    await waitFor(() => old.waiting);
    final last = await a.core.react(b.id, target, '😂');
    await waitFor(() => last.waiting);
    expect(y.frames, isEmpty);
    expect((await a.core.db.pendingMessages()).single['id'], last.id);
    x.reject = false;
    await waitFor(() => last.status == 'delivered', 15000);
    expect(last['deliveryRoute'], 'smp');
    expect(y.frames, hasLength(1));
    expect(
      b.state.msgs(a.id)!.singleWhere((m) => m['reaction'] != null).text,
      '😂',
    );
    expect(await a.core.db.hasMsg(old.id), isFalse);
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test('SMP withdrawal supersedes the reaction awaiting its receipt', () async {
    final x = Mailbox(), y = Mailbox();
    final (a, b) = await cellular(x, y);
    final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id).id;
    y.hold = true;
    final old = await a.core.react(b.id, target, '👍');
    await waitFor(() => y.submissions.containsValue('sndSent'));
    expect(await a.core.db.isQueued(old.id), isTrue);
    y.hold = false;
    final last = await a.core.react(b.id, target, '✖️');
    await waitFor(() => last.status == 'delivered');
    expect(last['deliveryRoute'], 'smp');
    expect(
      b.state
          .msgs(a.id)!
          .where((m) => m['reaction'] != null)
          .map((m) => m.text),
      ['👍', '✖️'],
    );
    expect(await a.core.db.hasMsg(old.id), isFalse);
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test(
    'SimpleX submission without a receipt keeps a single queued copy',
    () async {
      final x = Mailbox(), y = Mailbox();
      final (a, b) = await cellular(x, y);
      x.hold = true;
      final m = await a.core.sendText(b.id, 'în așteptare');
      await waitFor(() => (m['smpItems'] as Map?)?[b.id] == 0);
      await pause(1200);
      expect(m.status, isNot('delivered'));
      expect(x.submissions, hasLength(1));
      expect(
        b.state.msgs(a.id)?.any((row) => row.id == '${a.id}.${m.id}'),
        isNot(true),
      );
    },
  );
  test('Radio only and opt-out both stop transport', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.emit('radioOnly', {'enabled': true});
    await waitFor(() => !x.running);
    a.mesh.offline = true;
    await a.core.sendText(b.id, 'radio');
    expect(y.frames, isEmpty);
    await a.core.mobile.disable();
    a.mesh.emit('radioOnly', {'enabled': false});
    await pause(300);
    expect(x.running, false);
    expect(a.core.mobile.available(b.id), false);
  });
  test('XFTP accepts only opaque file names and bounded encrypted lengths', () {
    final token = 'a' * 32;
    Map item(
      String name, {
      int size = 22,
      String protocol = 'xftp',
      String? path,
    }) => {
      'meta': {'itemId': 5},
      'content': {
        'type': 'rcvMsgContent',
        'msgContent': {'type': 'file', 'text': 'X1.caption'},
      },
      'file': {
        'fileId': 1,
        'fileName': name,
        'fileSize': size,
        'fileProtocol': protocol,
        'fileStatus': {'type': 'rcvInvitation'},
        if (path != null) 'fileSource': {'filePath': path},
      },
    };
    expect(SxFile.parse(item('$token.mxf'))?.item, 5);
    final sample = item('$token.mxf');
    final status = <String, Object>{
      'type': 'rcvTransfer', 'rcvProgress': 12, 'rcvTotal': 22,
    };
    sample['file']['fileStatus'] = status;
    expect(SxFile.parse(sample)?.transferred, 12);
    for (final n in [-1, 23, '12']) {
      status['rcvProgress'] = n;
      expect(SxFile.parse(sample)?.transferred, isNull);
    }
    status['rcvProgress'] = 1;
    status['rcvTotal'] = 3;
    expect(SxFile.parse(sample)?.transferred, isNull);
    expect(SxFile.parse(item('../$token.mxf')), isNull);
    expect(SxFile.parse(item('$token.mxf', path: '/tmp/test')), isNull);
    expect(SxFile.parse(item('$token.mxf', protocol: 'smp')), isNull);
    expect(SxFile.parse(item('$token.mxf', size: 2000000000)), isNull);
    expect(xftpWireSize(xftpLimit), lessThan(1000000000));
    expect(xftpWireSize(262145), 262177);
  });
  final library = Platform.environment['TEST_SIMPLEX_LIB'];
  if (library != null) {
    TestWidgetsFlutterBinding.ensureInitialized();
    test('Messenger through native SimpleX and private SMP', () async {
      final smp = File(
        Platform.environment['TEST_SMP_FILE']!,
      ).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
        throw StateError('Local SMP only');
      }
      final dir = await Directory.systemTemp.createTemp('test-mobile');
      addTearDown(() => dir.delete(recursive: true));
      Future<LocalEngine> make(String name) async => LocalEngine(
        await NativeSimplex.open(
          '${dir.path}/$name',
          hex(random(32)),
          library: library,
        ),
        smp,
        folder: '${dir.path}/$name-files',
      );
      final one = await make('a'), two = await make('b');
      if (Platform.environment['TEST_HANDOVER'] == '1') {
        final (a, b) = await pair(one, two, legacy: false);
        for (final (u, peer) in [(a, b), (b, a)]) {
          await u.core.saveSettings({'readReceipts': true});
          u.mesh.offline = true;
          u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
        }
        await waitFor(
          () => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty,
        );
        // Background peer refresh can already own the native contact query.
        // Wait just for that read, before timing any handover or delivery.
        Future<SxContact> remoteContact() async {
          final elapsed = Stopwatch()..start();
          while (true) {
            try {
              return (await two.contacts()).first;
            } on StateError catch (error) {
              if (error.message != 'SimpleX maintenance pending' ||
                  elapsed.elapsedMilliseconds >= 3000) {
                rethrow;
              }
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
          }
        }

        final remote = await remoteContact();
        expect(await two.subscription(remote.id, remote.connection), isTrue);
        await a.core.setVerified(b.id, 'manual');
        await b.core.setVerified(a.id, 'manual');
        expect(await a.core.mobile.diagnoseAndRepair(b.id), 'd209Confirmed');
        expect(a.core.mobile.confirmedRecently(b.id), isTrue);
        debugPrint('209 native SMP reciprocal check confirmed');
        final delays = <int>[];
        for (var i = 0; i < 20; i++) {
          final start = Stopwatch()..start();
          for (final u in [if (i % 3 != 1) a, if (i % 3 != 0) b]) {
            path(u, i.isEven ? 'mobile' : 'wifi', i + 2);
            await waitFor(() => u.core.internet.generation == i + 2);
          }
          debugPrint('round $i, sending');
          final m = await a.core.sendText(b.id, 'wire $i');
          final r = await b.core.sendText(a.id, 'reply $i');
          await waitFor(
            () => m.status == 'delivered' && r.status == 'delivered',
            15000,
          ).catchError((Object error, StackTrace trace) {
            debugPrint(
              'delivery ${m.status}, ${r.status} available ${a.core.mobile.available(b.id)} ${b.core.mobile.available(a.id)} saved ${b.state.msgs(a.id)?.length} ${a.state.msgs(b.id)?.length}',
            );
            Error.throwWithStackTrace(error, trace);
          });
          debugPrint('round $i, delivered in ${start.elapsedMilliseconds} ms');
          delays.add(start.elapsedMilliseconds);
          for (final (u, peer, item) in [(a, b, r), (b, a, m)]) {
            expect(await u.core.db.hasMsg('${peer.id}.${item.id}'), true);
            expect(
              u.state.msgs(peer.id)!.where((row) => row.text == item.text),
              hasLength(1),
            );
            u.core.markRead(peer.id);
          }
          await waitFor(
            () => m['readByPeer'] == true && r['readByPeer'] == true,
            10000,
          );
        }
        for (final (u, peer) in [(a, b), (b, a)]) {
          expect(u.state.outbox, isEmpty);
          expect(
            u.state
                .msgs(peer.id)!
                .where((row) => row.from == peer.id)
                .map((row) => row.text),
            [
              u == a ? 'hello' : 'hi',
              for (var i = 0; i < 20; i++) u == a ? 'reply $i' : 'wire $i',
            ],
          );
        }
        debugPrint(
          'SMP transitions=20 unique=40 receipts=40 reads=40 deliveryMs=$delays',
        );
        return;
      }
      if (Platform.environment['TEST_REMOTE_INVITE'] == '1') {
        await remotePair(one, two);
        return;
      }
      if (Platform.environment['TEST_XFTP_FILE'] == null) {
        await offline(one, two, legacy: false);
        return;
      }
      final (sender, recipient) = await pair(one, two, legacy: false);
      // Reuse the same authenticated pairing and both live overlay routes.
      // Reverse the file flow without creating a third independent pairing.
      for (var direction = 0; direction < (_mixedOverlayFixture ? 2 : 1); direction++) {
      final a = direction == 0 ? sender : recipient;
      final b = direction == 0 ? recipient : sender;
      final sourceEngine = direction == 0 ? one : two;
      final targetEngine = direction == 0 ? two : one;
      final offlineGeneration = 2 + direction * 2;
      final onlineGeneration = offlineGeneration + 1;
      // Model the Android picker and compare every byte across real XFTP.
      // A JVM bridge runs the actual Kotlin cipher when supplied.
      final cp = Platform.environment['TEST_XFTP_CLASSPATH'];
      final size = cp == null ? 525481 : 8 * 1024 * 1024 + 971;
      final data = random(cp == null ? xftpWireSize(size) : size);
      var key = random(32);
      final source = File('${dir.path}/synthetic');
      final output = File('${dir.path}/output');
      Future<String> runJvm(String mode, File plain, File wire) async {
        final run = await Process.run(
          'java',
          ['-cp', cp!, 'XftpLoopback', mode, plain.path, wire.path, '$size'],
          environment: {'TEST_XFTP_KEY': base64Encode(key)},
        );
        if (run.exitCode != 0) {
          throw StateError('File cipher failed: ${run.stderr}');
        }
        return (run.stdout as String).trim();
      }

      var checks = 0;
      final bridge =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      bridge.setMockMethodCallHandler(documentChannel, (call) async {
        if (call.method == 'discardPick') return null;
        if (call.method == 'xftpCapacity') {
          expect(call.arguments['size'], size);
          return true;
        }
        final file = File(call.arguments['path'] as String);
        if (call.method == 'xftpSeal') {
          if (cp == null) {
            await file.writeAsBytes(data);
          } else {
            await source.writeAsBytes(data);
            key = base64Decode(await runJvm('seal', source, file));
          }
          return key;
        }
        if (call.method == 'xftpCheck' || call.method == 'xftpSave') {
          expect(call.arguments['key'], key);
          if (cp != null) await runJvm('open', output, file);
          final actual = await (cp == null ? file : output).readAsBytes();
          expect(actual.length, data.length);
          for (var i = 0; i < actual.length; i++) {
            if (actual[i] != data[i]) fail('Wrong file at $i');
          }
          checks++;
          return true;
        }
        throw UnsupportedError(call.method);
      });
      addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
      for (final (u, other) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
      }
      if (_liveOverlayFixture) {
        await waitFor(() => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty);
      }
      path(b, 'none', offlineGeneration);
      await waitFor(() => !targetEngine.running);
      expect(a.core.xftp.available(b.id), true);
      await a.core.xftp.send(b.id, 'Dosar/Probă.dat', size, 'token');
      final sent = a.state.msgs(b.id)!.last;
      expect(sent['deliveryRoute'], 'xftp');
      await waitFor(() => sent.status == 'xftpSent', 30000);
      expect(sent.status, isNot('delivered'));
      path(a, 'none', offlineGeneration);
      await waitFor(() => !sourceEngine.running);
      path(b, 'mobile', onlineGeneration);
      final received = await waitFor(
        () => b.state
            .msgs(a.id)
            ?.where((m) => m['deliveryRoute'] == 'xftp' && m.from == a.id)
            .firstOrNull,
        20000,
      );
      expect(received.att!['name'], 'Probă.dat');
      expect(checks, 0);
      await b.core.xftp.open(received);
      await waitFor(() => received['xfSaved'] == true, 20000);
      expect(await b.core.xftp.open(received), true);
      expect(checks, 2);
      path(a, 'wifi', onlineGeneration);
      await waitFor(() => sent.status == 'delivered', 15000);
      expect(
        b.state.msgs(a.id)!.where((m) => m['deliveryRoute'] == 'xftp' && m.from == a.id).length,
        1,
      );
      await b.core.removeMessage(a.id, received.id);
      expect(File('${targetEngine.filesFolder}/${sent.id}.mxf').existsSync(), false);
      if (_mixedOverlayFixture) {
        expect(a.core.verifiedMessageTransport, _fixtureRoute(second: direction == 1));
        expect(b.core.verifiedMessageTransport, _fixtureRoute(second: direction == 0));
        debugPrint('PASS: mixed XFTP direction $direction, exact file bytes and receipt');
      }
      }
    }, timeout: Timeout(Duration(seconds: _liveOverlayFixture ? 600 : 180)));
  }
}
