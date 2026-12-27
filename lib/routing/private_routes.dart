import '../util/document_name.dart';
import 'briar_chunks.dart';
import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails;
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'dart:math';

import 'package:crypto/crypto.dart';

enum PrivateRoute { session, briar, nostr }

// Retain the old route identifiers to read historical delivery receipts.
bool enabledMessengerRoutes(List<PrivateRoute> routes) =>
    routes.isNotEmpty &&
    routes.toSet().length == routes.length &&
    routes.every(
      (route) => route == PrivateRoute.briar || route == PrivateRoute.nostr,
    );

// Keep native error text, endpoint names and keys out of logs and UI.
String nostrFailureLabel(Exception error) {
  if (error is! PlatformException ||
      error.code != 'relayUnavailable' ||
      error.details is! List) {
    return '';
  }
  const safe = {
    'TLS',
    'DNS',
    'proxy',
    'HTTP 502',
    'HTTP 503',
    'HTTP 504',
    'backoff',
    'refused',
    'unreachable',
    'timeout',
  };
  final categories = (error.details as List)
      .whereType<String>()
      .where(safe.contains)
      .toSet();
  return (categories.toList()..sort()).join(', ');
}

class NostrInboxSchedule {
  int _empty = 0;
  int _due = 0;
  bool ready(int now) => now >= _due;
  void wake() {
    _empty = _due = 0;
  }

  void complete(int now, {required bool background, required bool active}) {
    _empty = active ? 0 : min(3, _empty + 1);
    _due =
        now +
        min(
          background ? 300000 : 60000,
          (background ? 60000 : 15000) << _empty,
        );
  }
}

/// Only cache confirmed absences. Direct pairing and manual recovery bypass this.
class BriarScanCache {
  final _absent = <String, ({String slot, int until})>{};
  bool shouldRead(String id, String slot, int now) {
    final item = _absent[id];
    return item == null || item.slot != slot || now >= item.until;
  }

  void missing(String id, String slot, int now) {
    if (_absent.length >= 4096) _absent.remove(_absent.keys.first);
    _absent[id] = (
      slot: slot,
      until: now + const Duration(minutes: 15).inMilliseconds,
    );
  }

  void invalidate(String? id) {
    if (id == null) {
      _absent.clear();
    } else {
      _absent.remove(id);
    }
  }
}

/// Only a recent verified listener on the current network can carry BSP.
/// Individual SMP mailbox errors are tracked separately.
bool torProxyReady({
  required bool permitted,
  required bool running,
  required int? port,
  required bool networkReported,
  required int nowMs,
  required int nextCheckMs,
  required int syncFailures,
}) =>
    permitted &&
    running &&
    networkReported &&
    syncFailures == 0 &&
    port != null &&
    port > 0 &&
    port <= 65535 &&
    nextCheckMs > 0 &&
    nowMs < nextCheckMs + 6000;

/// Optional Onion is scoped to Bramble. Strict profiles reject every direct link.
bool privateTransportAllowed({
  required bool maximum,
  required bool torSmp,
  required bool onion,
  required bool ready,
  required bool viaTor,
  bool optionalOnion = false,
}) => viaTor
    ? (maximum && torSmp || !maximum && !torSmp && optionalOnion) &&
          onion &&
          ready
    : !maximum && !torSmp;

/// Transport-independent scheduling for sealed Messenger frames.
abstract class PrivateRoutes {
  // A native handle has its own read deadline, backoff and cancellation.
  // Non-native adapters retain their existing single mailbox.
  List<PrivateRoutes> get inboxes => [this];
  List<PrivateRoute> get routes;
  bool sameMailbox(PrivateRoutes other);
  bool _closed = false;
  bool get closed => _closed;
  void close() {
    _closed = true;
  }

  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  );

  final _clock = Stopwatch()..start();
  final _retry = <PrivateRoute, ({int failures, int due})>{};
  final _busy = <PrivateRoute>{};
  final _random = Random.secure();
  final _inbox = NostrInboxSchedule();
  bool _background = false;
  bool due(PrivateRoute route) =>
      route != PrivateRoute.nostr || _inbox.ready(_clock.elapsedMilliseconds);

  void readFailed(PrivateRoute route) {
    if (route == PrivateRoute.nostr) {
      _nostrFailed = true;
      _inbox.complete(
        _clock.elapsedMilliseconds,
        background: _background,
        active: false,
      );
    }
  }

  // One earlier check while the other endpoint is preparing the next batch.
  // Empty inboxes immediately return to normal backoff.
  void expectFileWindow() {
    if (_closed || _readFailures != 0 || !routes.contains(PrivateRoute.nostr)) {
      return;
    }
    _inbox.wake();
    pollAt = min(
      pollAt,
      _clock.elapsedMilliseconds + (_background ? 6000 : 2000),
    );
  }

  bool _pendingWake = false, _retriedWake = false, _nostrFailed = false;
  void wakeNostr({bool recovery = false}) {
    if (_closed || !routes.contains(PrivateRoute.nostr)) return;
    if (polling) {
      _pendingWake = true;
      return;
    }
    if (_nostrFailed || _readFailures != 0) {
      if (!recovery || _retriedWake) return;
      _retriedWake = true;
    }
    _inbox.wake();
    pollAt = 0;
  }

  bool polling = false;
  int _readFailures = 0;
  bool endPoll(bool online, {bool superseded = false}) {
    polling = false;
    // A discarded read of the local Bramble inbox says nothing about the
    // replacement network. Do not penalise the next valid circuit.
    if (superseded &&
        !_closed &&
        routes.length == 1 &&
        routes.single == PrivateRoute.briar) {
      _readFailures = pollAt = 0;
      return false;
    }
    // A successful Briar read must not reset Nostr's retry allowance.
    final resume =
        _pendingWake &&
        !_closed &&
        routes.contains(PrivateRoute.nostr) &&
        ((online && !_nostrFailed) || !_retriedWake);
    _pendingWake = false;
    if (resume) {
      _retriedWake = !online || _nostrFailed;
      _inbox.wake();
      pollAt = 0;
      return true;
    }
    if (online) {
      _readFailures = 0;
    } else {
      _readFailures = min(_readFailures + 1, 5);
      pollAt = max(
        pollAt,
        _clock.elapsedMilliseconds +
            (10000 << _readFailures) +
            _random.nextInt(5000),
      );
    }
    return false;
  }

  int pollAt = 0;
  bool beginPoll(bool background, {bool Function(PrivateRoute)? eligible}) {
    if (_closed || polling || _clock.elapsedMilliseconds < pollAt) return false;
    // A configured but unavailable Onion route must not count as a
    // failed poll while the independent Nostr mailbox is sleeping.
    if (!routes.any((r) => due(r) && (eligible?.call(r) ?? true))) return false;
    _background = background;
    polling = true;
    // Bramble reads its on-device inbox. Nostr retains its independent
    // remote polling schedule via due(), including after empty reads.
    pollAt =
        _clock.elapsedMilliseconds +
        (routes.contains(PrivateRoute.briar)
            ? (background ? 8000 : 2000)
            : (background ? 60000 : 15000));
    return true;
  }

  Future<PrivateRoute?> submit(
    Uint8List packet,
    bool Function() current, {
    PrivateRoute? reply,
    int offset = 0,
  }) async {
    if (packet.isEmpty || packet.length > 14000) return null;
    final order = reply == null
        ? List.generate(
            routes.length,
            (i) => routes[(offset + i) % routes.length],
          )
        : [reply];
    for (final route in order) {
      if (_closed || !current()) break;
      final retry = _retry[route];
      if ((_clock.elapsedMilliseconds < (retry?.due ?? 0)) ||
          !_busy.add(route)) {
        continue;
      }
      try {
        await exchange(route, 'send', base64Encode(packet), current);
        _retry.remove(route);
        if (route == PrivateRoute.nostr && reply == null && current()) {
          wakeNostr(recovery: true);
        }
        return route; // Transport submission only. Never a delivery receipt.
      } on Exception {
        final failures = min(6, (retry?.failures ?? 0) + 1);
        _retry[route] = (
          failures: failures,
          due:
              _clock.elapsedMilliseconds +
              (3000 << failures) +
              _random.nextInt(3000),
        );
      } finally {
        _busy.remove(route);
      }
    }
    return null;
  }

  Future<void> read(
    PrivateRoute route,
    bool Function() current,
    Future<bool> Function(Uint8List) receive,
  ) async {
    final budget = Stopwatch()..start();
    final seen = <String>{};
    final nostr = route == PrivateRoute.nostr;
    // Bound a burst so one busy mailbox cannot starve the other routes.
    for (
      var page = 0;
      page < (nostr ? 5 : 1) && current() && !_closed;
      page++
    ) {
      if (page > 0 && budget.elapsedMilliseconds >= 12000) break;
      var progress = false;
      final result = await exchange(route, 'read', '', current);
      final packets = result['packets'];
      if (packets is! List || packets.length > 8) {
        throw const FormatException('batch');
      }
      final older = nostr && result['older'] == true;
      if (nostr && (page == 0 || packets.isNotEmpty) && current()) {
        _inbox.complete(
          _clock.elapsedMilliseconds,
          background: _background,
          active: packets.isNotEmpty || older,
        );
      }
      for (final item in packets) {
        if (!current() || _closed) return;
        if (item is! String || item.length > 18668) {
          throw const FormatException('packet');
        }
        final bytes = base64Decode(item);
        if (bytes.isEmpty || bytes.length > 14000) {
          throw const FormatException('size');
        }
        final digest = sha256.convert(bytes).toString();
        if (nostr && !seen.add(digest)) continue;
        final accepted = await receive(bytes);
        if (current() && !_closed) {
          await exchange(
            route,
            accepted ? 'consume' : 'defer',
            digest,
            current,
          );
          if (accepted) progress = true;
        }
      }
      if (!older && (packets.length < 8 || !progress)) break;
    }
    if (nostr && current() && !_closed) {
      _nostrFailed = _retriedWake = false;
    }
  }
}

/// Only public addressing data and Signal ciphertext are exchanged with Android.
class NativeNostr extends PrivateRoutes {
  NativeNostr._(
    this._handle,
    this._peer, [
    this.kind = PrivateRoute.nostr,
    this.viaTor = false,
  ]);
  final bool viaTor;
  final PrivateRoute kind;
  final String _handle, _peer;
  static const _nostr = MethodChannel('messenger/nativeRoutes');
  static const _peers = MethodChannel('messenger/peerRoutes');
  MethodChannel get _channel => kind == PrivateRoute.nostr ? _nostr : _peers;

  static final _briarLink = RegExp(r'^(briar://)?[a-z2-7]{53}$');

  static Future<String> briarProbe(
    String slot, {
    String? own,
    String? peer,
    bool listen = false,
  }) async {
    if ((own == null) != (peer == null) ||
        (peer != null &&
            (!_briarLink.hasMatch(peer) ||
                !_briarLink.hasMatch(own!) ||
                peer.replaceFirst('briar://', '') ==
                    own.replaceFirst('briar://', '')))) {
      throw const FormatException('link');
    }
    final result = await _peers
        .invokeMethod<Object>(peer == null ? 'briarLink' : 'briarCheck', {
          'slot': slot,
          'route': 'briar',
          'tor': true,
          'listen': listen,
          'own': own,
          'peer': peer,
        })
        .timeout(Duration(seconds: peer == null ? 60 : 185));
    if (peer == null && result is String && _briarLink.hasMatch(result)) {
      return result;
    }
    if (peer != null && result == true) return own!;
    throw StateError('handshake');
  }

  static Future<String> identity(
    String slot,
    PrivateRoute route, {
    bool tor = false,
  }) async {
    if (route == PrivateRoute.session || (tor && route != PrivateRoute.briar)) {
      throw const FormatException('route');
    }
    if (route == PrivateRoute.nostr) return publicKey(slot);
    final value = await _peers.invokeMethod<String>('public', {
      'slot': slot,
      'route': route.name,
      'tor': tor,
    });
    if (value == null || !_validBriarPeer(value, tor)) {
      throw const FormatException('identity');
    }
    return value;
  }

  static bool _validBriarPeer(String value, bool tor) => RegExp(
    tor
        ? r'^[0-9a-f]{64}[.][0-9a-f]{64}[.][a-z2-7]{56}$'
        : r'^[0-9a-f]{64}[.][0-9a-f]{64}$',
  ).hasMatch(value);

  static Future<String?> wifiAddress(String slot) => _peers
      .invokeMethod<String>('wifiAddress', {'route': 'briar', 'slot': slot})
      .timeout(const Duration(seconds: 3));

  static Future<NativeNostr> pair(
    String slot,
    PrivateRoute route,
    String own,
    String peer,
    String ip, {
    bool tor = false,
    bool automatic = false,
  }) async {
    if (route != PrivateRoute.briar ||
        (tor && ip.isNotEmpty) ||
        !_validBriarPeer(own, tor) ||
        !_validBriarPeer(peer, tor) ||
        peer.split('.').first == own.split('.').first ||
        peer == own) {
      throw const FormatException('peer');
    }
    final handle = await _peers.invokeMethod<String>('open', {
      'slot': slot,
      'route': route.name,
      'tor': tor,
      'own': own,
      'peer': peer,
      'ip': ip,
      if (automatic) 'automatic': true,
    });
    if (handle == null || handle.isEmpty) throw StateError('unavailable');
    return NativeNostr._(handle, peer, route, tor);
  }

  static final _key = RegExp(r'^[0-9a-f]{64}$');

  @override
  List<PrivateRoute> get routes => [kind];
  @override
  bool sameMailbox(PrivateRoutes other) =>
      other is NativeNostr &&
      other.kind == kind &&
      other._peer.split('.').first == _peer.split('.').first;

  static Future<String> publicKey(String slot) async {
    final key = await _nostr.invokeMethod<String>('public', {'slot': slot});
    if (key == null || !_key.hasMatch(key)) throw const FormatException('key');
    return key;
  }

  static Future<NativeNostr> open(
    String slot,
    String own,
    String relay,
    String peer,
    bool authenticate, {
    bool tor = false,
  }) async {
    final addresses = relay.split(';').map((e) => e.trim()).toList();
    if (!_key.hasMatch(slot) ||
        !_key.hasMatch(own) ||
        !_key.hasMatch(peer) ||
        peer == own ||
        relay.length > 512 ||
        addresses.length > 3) {
      throw const FormatException('address');
    }
    final unique = <Uri>{};
    for (final address in addresses) {
      final url = Uri.tryParse(address);
      if (url == null ||
          url.scheme != 'wss' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          url.hasQuery ||
          url.hasFragment ||
          url.port > 65535 ||
          url.hasPort && url.port == 0 ||
          !unique.add(url)) {
        throw const FormatException('address');
      }
    }
    final opening = _nostr.invokeMethod<String>('open', {
      'slot': slot,
      'own': own,
      'relay': addresses.join(';'),
      'peer': peer,
      'auth': authenticate,
      if (tor) 'tor': true,
    });
    final handle = await opening.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        // Android assigns a unique handle per open, even after a retry.
        unawaited(
          opening
              .then<void>((lateHandle) {
                if (lateHandle != null && lateHandle.isNotEmpty) {
                  NativeNostr._(lateHandle, peer).close();
                }
              })
              .catchError((Object _) {}),
        );
        throw TimeoutException('Nostr open');
      },
    );
    if (handle == null || handle.isEmpty) throw StateError('unavailable');
    return NativeNostr._(handle, peer, PrivateRoute.nostr, tor);
  }

  @override
  void close() {
    if (closed) return;
    super.close();
    unawaited(
      _channel.invokeMethod<void>('close', {'handle': _handle}).catchError((
        Object error,
      ) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: StateError('native route close: ${error.runtimeType}'),
          ),
        );
      }),
    );
  }

  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    if (closed || !current() || route != kind) {
      throw const FormatException('inactive');
    }
    final result = await _channel
        .invokeMethod<Object>(action, {
          'handle': _handle,
          if (kind != PrivateRoute.nostr) 'route': kind.name,
          if (action == 'send') 'frame': base64Decode(data),
          if (action == 'consume' || action == 'defer') 'digest': data,
        })
        .timeout(Duration(seconds: viaTor ? 60 : 20));
    if (closed || !current()) throw const FormatException('expired');
    final nativePage = kind == PrivateRoute.nostr && result is Map
        ? result
        : null;
    final frames = nativePage == null ? result : nativePage['packets'];
    if (action == 'read' && frames is List && frames.length <= 8) {
      final packets = <String>[];
      for (final bytes in frames) {
        if (bytes is! Uint8List ||
            bytes.isEmpty ||
            bytes.length > 14000 ||
            bytes.first != 1) {
          throw const FormatException('frame');
        }
        packets.add(base64Encode(bytes));
      }
      return {
        'packets': packets,
        if (nativePage?['older'] == true) 'older': true,
      };
    }
    if (result != true || action == 'read') {
      throw const FormatException('failed');
    }
    return const {'ok': true};
  }
}

/// Each native transport owns its own handle. All share Messenger's outbox.
class NativeRouteSet extends PrivateRoutes {
  final Map<PrivateRoute, NativeNostr> _links = {};

  // A restart on just one phone rotates its ephemeral Onion address.
  // Keep the local listener and both previously authenticated pins.
  Future<void> moveBriarOnion(String peer) async {
    final link = _links[PrivateRoute.briar];
    if (closed ||
        link == null ||
        link.closed ||
        !link.viaTor ||
        !NativeNostr._validBriarPeer(peer, true) ||
        peer.substring(0, 129) != link._peer.substring(0, 129)) {
      throw const FormatException('unpaired onion');
    }
    final ok = await NativeNostr._peers
        .invokeMethod<bool>('moveOnion', {
          'handle': link._handle,
          'route': 'briar',
          'host': peer.split('.').last,
        })
        .timeout(const Duration(seconds: 5));
    if (ok != true || link.closed) throw StateError('inactive');
  }

  @override
  List<PrivateRoutes> get inboxes => [
    for (final route in routes) _links[route]!,
  ];

  @override
  void wakeNostr({bool recovery = false}) =>
      _links[PrivateRoute.nostr]?.wakeNostr(recovery: recovery);

  @override
  void expectFileWindow() => _links[PrivateRoute.nostr]?.expectFileWindow();

  NativeRouteSet(NativeNostr first) {
    add(first);
  }
  bool get viaTor =>
      _links.isNotEmpty && _links.values.every((link) => link.viaTor);
  bool usesTor(PrivateRoute route) => _links[route]?.viaTor == true;
  void add(
    NativeNostr link, {
    bool optionalOnion = false,
    bool upgradeLan = false,
  }) {
    if (upgradeLan) {
      final old = _links[PrivateRoute.briar];
      if (!optionalOnion ||
          closed ||
          old == null ||
          old.closed ||
          old.viaTor ||
          link.closed ||
          link.kind != PrivateRoute.briar ||
          !link.viaTor ||
          link._peer.substring(0, 129) != old._peer) {
        throw const FormatException('unpaired upgrade');
      }
      // Only replace the LAN handle after the new listener opened with both
      // pinned keys. Keep the Nostr mailbox and its retry schedule intact.
      _links[PrivateRoute.briar] = link;
      _retry.remove(PrivateRoute.briar);
      old.close();
      return;
    }
    if (_links.isNotEmpty &&
        viaTor != link.viaTor &&
        !(optionalOnion &&
            link.kind == PrivateRoute.briar &&
            link.viaTor &&
            _links.containsKey(PrivateRoute.nostr)) &&
        !(optionalOnion &&
            link.kind == PrivateRoute.nostr &&
            !link.viaTor &&
            usesTor(PrivateRoute.briar))) {
      throw StateError('transport policy');
    }
    if (closed || _links.containsKey(link.kind)) {
      throw StateError('already configured');
    }
    _links[link.kind] = link;
    if (link.kind == PrivateRoute.nostr) wakeNostr();
  }

  void remove(PrivateRoute kind) {
    _links.remove(kind)?.close();
    _retry.remove(kind);
  }

  @override
  List<PrivateRoute> get routes => [
    PrivateRoute.briar,
    PrivateRoute.nostr,
  ].where(_links.containsKey).toList();
  @override
  bool sameMailbox(PrivateRoutes other) => _links.values.any(
    (item) => other is NativeRouteSet
        ? other.sameMailbox(item)
        : item.sameMailbox(other),
  );
  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    final link = _links[route];
    if (link == null || closed) throw const FormatException('inactive');
    return link.exchange(route, action, data, current);
  }

  @override
  void close() {
    super.close();
    for (final link in _links.values) {
      link.close();
    }
    _links.clear();
  }
}

/// Dedicated foreground conversation. Its plaintext is never passed to the
/// Messenger fallback queue and the handle is valid for one Tor stream only.
class BriarWindow {
  BriarWindow(this.slot, this.current, this.load, this.persist);
  final String slot;
  final bool Function() current;
  final Future<Map> Function() load;
  final Future<void> Function(Map value) persist;
  static const _channel = MethodChannel('messenger/peerRoutes');
  String? _handle;
  bool closed = false, ready = false;
  String authorScope = '';
  bool privateGroups = false;
  bool get canQueueGroups => !ready || privateGroups;
  bool groupFiles = false;
  String author = '', _saved = '';
  int _ackThrough = 0;
  final entries = <Map>[];
  bool _writing = false;
  bool automatic = false;
  bool _envelopes = false, _rejected = false;
  bool get canRelay =>
      ready &&
      connected &&
      !closed &&
      !_reconnect &&
      _envelopes &&
      current() &&
      _online;
  Future<bool> Function(Uint8List)? onEnvelope;
  void Function()? onRelayReady;
  final retries = <String, ({int at, int attempts})>{};
  Future<bool> relay(Uint8List bytes) async {
    if (!canRelay ||
        bytes.isEmpty ||
        bytes.length > 14000 ||
        bytes.first != 1) {
      return false;
    }
    final handle = _handle;
    try {
      final mid = await _call<String>('briarEnvelope', {'data': bytes});
      return canRelay &&
          handle == _handle &&
          RegExp(r'^[a-f0-9]{64}$').hasMatch(mid);
    } on PlatformException catch (e) {
      issue = e.code;
      return false;
    } on StateError {
      return false;
    }
  }

  bool Function()? network;
  bool Function()? checkingTor;
  String? issue;
  int revision = 0;
  int minor = 0;
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;
  final _expired = <String>{};
  bool _reconnect = false;
  int _networkGeneration = 0;
  void networkChanged() {
    _networkGeneration++;
    _due = 0;
    _tries = 0;
    // A one-shot pairing has no resumable identity yet. Invalidate its
    // old socket too, but never replay the consumed invitation.
    _reconnect = connected;
    if (connected && !automatic) issue = 'handover';
  }

  Timer? _cleanup;
  bool expired(Map row) =>
      (row['expires'] as int? ?? 0) > 0 && now() >= (row['expires'] as int);
  void _schedule() {
    _cleanup?.cancel();
    if (closed) return;
    final deadlines = entries.map((r) => r['expires']).whereType<int>();
    if (deadlines.isEmpty) return;
    _cleanup = Timer(
      Duration(milliseconds: max(50, deadlines.reduce(min) - now())),
      () async {
        if (_writing) {
          _schedule();
          return;
        }
        try {
          await purge();
        } catch (e) {
          issue = 'storage';
          _cleanup?.cancel();
          _cleanup = Timer(const Duration(seconds: 10), _schedule);
        }
      },
    );
  }

  // Older encrypted histories may lack individual BSP attachment IDs.
  Iterable<String> _receivedIds(Map row) sync* {
    if (row['out'] != false) return;
    if (row['mid'] case final String mid) yield mid;
    for (final part in row['parts'] as List? ?? []) {
      if (part['id'] case final String id) yield id;
    }
  }

  Future<void> purge() async {
    if (closed || _writing || !entries.any(expired)) return;
    _writing = true;
    try {
      final keep = <Map>[];
      for (final r in entries) {
        if (!expired(r)) {
          keep.add(r);
          continue;
        }
        if (r['kind'] == 'invite' &&
            r['out'] == false &&
            hasRoomEvent(r['room'] as String, 'accept')) {
          // The proof remains necessary to join and validate future posts.
          // Drop the personal note without revoking accepted membership.
          keep.add(
            {
              ...r,
              'event': Map.of(r['event'] as Map)
                ..remove('note')
                ..remove('inviteTimer'),
            }..remove('expires'),
          );
          continue;
        }
        // An offline LEAVE needs the original invitation timestamp when
        // Bramble rebuilds the response after restart. Never retain its note.
        if (r['kind'] == 'invite' &&
            r['out'] == false &&
            entries.any(
              (row) =>
                  row['room'] == r['room'] &&
                  row['kind'] == 'decline' &&
                  row['out'] == true &&
                  row['pending'] == true,
            )) {
          keep.add({
            'room': r['room'],
            'kind': 'declineContext',
            'event': {
              'kind': 'invite',
              'room': r['room'],
              'id': r['mid'],
              'time': r['event']['time'],
            },
          });
        }
        _expired.addAll(_receivedIds(r));
      }
      await _save(keep);
      entries
        ..clear()
        ..addAll(keep);
    } finally {
      _writing = false;
      _schedule();
    }
  }

  bool get connected => _handle != null;
  final _inFlight = <int, int>{};
  final _clock = Stopwatch()..start();
  int _due = 0, _tries = 0;
  bool get _online => network?.call() ?? true;
  Future<void> _save(List<Map> rows) async {
    if (closed || !current()) throw StateError('inactive');
    await persist({
      'authorScope': authorScope,
      'author': author,
      'auto': automatic,
      'entries': rows,
      'expired': _expired.toList(),
      'minor': minor,
    });
    revision++;
  }

  static Future<void> forget(String slot) => _channel.invokeMethod<void>(
    'briarForget',
    {'route': 'briar', 'slot': slot},
  );

  Future<T> _call<T>(String method, Map<String, Object?> options) async {
    if (closed || !current() || !_online) throw StateError('inactive');
    if (_reconnect) throw StateError('handover');
    final generation = _networkGeneration;
    final value = await _channel.invokeMethod<T>(method, {
      'slot': slot,
      'route': 'briar',
      'tor': true,
      'handle': _handle,
      ...options,
    });
    if (generation != _networkGeneration) {
      if (method == 'briarStart' && value is String) {
        await _channel.invokeMethod<void>('briarClose', {
          'route': 'briar',
          'handle': value,
        });
      }
      throw StateError('handover');
    }
    if (value == null) throw StateError('no result');
    return value;
  }

  Future<void> restore() async {
    final prior = await load();
    if (closed || !current()) throw StateError('inactive');
    authorScope = prior['authorScope'] as String? ?? '';
    author = prior['author'] as String? ?? '';
    entries.addAll((prior['entries'] as List? ?? []).cast<Map>());
    automatic = author.isNotEmpty && prior['auto'] == true;
    minor = prior['minor'] as int? ?? 0;
    _expired.addAll((prior['expired'] as List? ?? []).cast<String>());
    await purge();
    _schedule();
  }

  Future<void> start(
    String own,
    String peer,
    bool listen, {
    String scope = '',
  }) async {
    final generation = _networkGeneration;
    await restore();
    if (generation != _networkGeneration) throw StateError('handover');
    if (author.isEmpty) authorScope = scope;
    await _attach(own, peer, listen, false);
  }

  Future<void> _attach(
    String own,
    String peer,
    bool listen,
    bool resume,
  ) async {
    _ackThrough = 0;
    _handle = await _call<String>('briarStart', {
      'own': own,
      'peer': peer,
      'listen': listen,
      'resume': resume,
      'authorScope': authorScope,
      'expected': author,
      'history': [
        for (final row in entries)
          if (row['event'] case final Map event)
            Map.of(event)
              ..remove('wire')
              ..remove('frame'),
      ],
      'known': <String>{
        ..._expired.toList().reversed.take(256),
        if (author.isNotEmpty)
          for (final row in entries) ..._receivedIds(row),
      }.toList(),
    });
    if (closed || !current() || !_online) {
      await _drop();
      throw StateError('changed');
    }
    issue = null;
  }

  Future<void> setAutomatic(bool value) async {
    if (author.isEmpty || closed) throw StateError('inactive');
    while (_writing && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (closed) throw StateError('inactive');
    _writing = true;
    final old = automatic;
    try {
      automatic = value;
      await _save(entries);
      if (!value) {
        await _drop();
      }
      _due = 0;
      _tries = 0;
      issue = null;
    } catch (_) {
      automatic = old;
      rethrow;
    } finally {
      _writing = false;
    }
  }

  Future<void> tick() async {
    if (closed || _writing) return;
    if (!current()) {
      await close();
      return;
    }
    if (_reconnect) {
      _reconnect = false;
      await _drop();
      return;
    }
    if (!_online) {
      // A slow background sweep can outlive the last circuit sample.
      // Keep the handle idle until verification completes. _call still
      // rejects all traffic and explicit handovers take precedence.
      if (connected && checkingTor?.call() == true) return;
      if (connected) {
        await _drop();
      }
      return;
    }
    final generation = _networkGeneration;
    try {
      if (!connected) {
        if (!automatic || _clock.elapsedMilliseconds < _due) return;
        _writing = true;
        try {
          await _attach('', '', false, true);
        } finally {
          _writing = false;
        }
      }
      await poll();
      if (ready) {
        _tries = 0;
        issue = null;
      }
    } catch (e) {
      if (closed) return;
      if (generation != _networkGeneration && automatic) {
        _reconnect = false;
        _due = 0;
        await _drop();
        return;
      }
      issue = e is StateError ? e.message : 'transport';
      if (e is PlatformException && e.code == 'pairingRequired') {
        issue = 'pairing';
      }
      if (issue == 'identity' || issue == 'pairing' || issue == 'full') {
        _writing = true;
        try {
          automatic = false;
          await _save(entries);
        } finally {
          try {
            await _drop();
          } finally {
            _writing = false;
          }
        }
        return;
      }
      _due =
          _clock.elapsedMilliseconds +
          (3000 << min(_tries++, 6)) +
          Random.secure().nextInt(2000);
      await _drop();
    }
  }

  void Function()? onClose;
  Future<void> close() async {
    closed = true;
    _cleanup?.cancel();
    onClose?.call();
    onClose = null;
    await _drop();
  }

  // Historical offers are explicitly authorised for one live session only.
  final _offers = <String, Map>{};
  final _offered = <String, int>{};
  bool unsupported = false;
  int get offersLeft => _offers.length;
  bool _eligible(Map r) =>
      r['out'] == true &&
      r['pending'] == false &&
      r['room'] == null &&
      r['file'] == null &&
      r['timer'] == null &&
      r['parts'] == null &&
      r['stamp'] is int &&
      r['mid'] is String &&
      r['text'] is String;
  int get shareable => entries.where(_eligible).length;
  void offerHistory() {
    if (!ready || closed || !current() || !_online || _offers.isNotEmpty) {
      throw StateError('inactive');
    }
    for (final r in entries.where(_eligible)) {
      _offers[r['mid'] as String] = r;
    }
  }

  Future<void> _syncHistory(Set<dynamic> acks) async {
    for (final id in _offered.keys.toList()) {
      if (acks.contains(id)) {
        _offered.remove(id);
        _offers.remove(id);
      } else if (_clock.elapsedMilliseconds - _offered[id]! > 120000) {
        throw StateError('timeout');
      }
    }
    if (!ready || _offered.length >= 8) return;
    for (final item in _offers.entries) {
      if (_offered.containsKey(item.key)) continue;
      final id = await _call<String>('briarOffer', {
        'text': item.value['text'],
        'stamp': item.value['stamp'],
        'mid': item.key,
      });
      if (id != item.key) throw StateError('identity');
      if (!closed) _offered[id] = _clock.elapsedMilliseconds;
      break;
    }
  }

  Future<void> _drop() async {
    _reconnect = false;
    _envelopes = false;
    _rejected = false;
    // The automatic session keeps the same peer across transport changes.
    // Preserve unconfirmed envelopes until their existing deadlines.
    if (closed || !automatic) retries.clear();
    _chunkFlight.clear();
    groupFiles = false;
    chunks = false;
    _offers.clear();
    _offered.clear();
    _inFlight.clear();
    _saved = '';
    ready = false;
    final id = _handle;
    _handle = null;
    if (id != null) {
      await _channel.invokeMethod<void>('briarClose', {
        'route': 'briar',
        'handle': id,
      });
    }
  }

  bool chunks = false;
  final _chunkFlight = <String, int>{};

  Future<void> _replace(int index, Map row) async {
    final next = List<Map>.of(entries);
    if (index < 0) {
      if (next.length >= 256) throw StateError('full');
      next.add(row);
    } else {
      next[index] = row;
    }
    await _save(next);
    entries
      ..clear()
      ..addAll(next);
  }

  Future<void> _receiveChunk(String mid, Uint8List raw) async {
    final row = BriarChunks.receive(entries, raw, mid);
    final index = entries.indexWhere(
      (r) => r['out'] == false && r['file'] == row['file'],
    );
    if (index < 0 && !_fits(row)) throw StateError('full');
    await _replace(index, row);
  }

  /// Pause scheduling, while retaining late ACKs from the current socket.
  Future<bool> pauseFile(String transfer, bool pause) async {
    while (_writing && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (closed || !current()) return false;
    final i = entries.indexWhere(
      (e) => e['out'] == true && e['file'] == transfer,
    );
    if (i < 0) return false;
    final row = entries[i];
    if ((row['done'] as List).length == (row['pieces'] as List).length) {
      return false;
    }
    if ((row['paused'] == true) == pause) return true;
    _writing = true;
    try {
      await _replace(i, {...row, 'paused': pause});
      if (pause) {
        for (final mid in (row['ids'] as Map).values) {
          _chunkFlight.remove(mid);
        }
      }
      return true;
    } finally {
      _writing = false;
    }
  }

  // An incoming message can hit the storage limit or fail validation.
  // Persist the independent outbound receipts first, in a single transaction.
  Future<void> _commitReceipts(Set<dynamic> acks) async {
    if (acks.isEmpty) return;
    final rows = List<Map>.of(entries);
    var changed = false;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row['out'] != true) continue;
      if (row['pending'] == true && acks.contains(row['mid'])) {
        rows[i] = {
          ...row,
          'pending': false,
          if (row['timer'] is int) 'expires': now() + (row['timer'] as int),
        };
        changed = true;
      }
      if (row['file'] == null) continue;
      final done = Set<int>.from(row['done'] as List);
      final before = done.length;
      for (final entry in (row['ids'] as Map).entries) {
        if (acks.contains(entry.value)) {
          done.add(int.parse(entry.key as String));
        }
      }
      if (done.length != before) {
        rows[i] = {...rows[i], 'done': done.toList()};
        changed = true;
      }
    }
    if (changed) {
      final resolved = rows
          .where(
            (r) =>
                r['kind'] == 'decline' &&
                r['out'] == true &&
                r['pending'] == false,
          )
          .map((r) => r['room'])
          .toSet();
      rows.removeWhere(
        (r) => r['kind'] == 'declineContext' && resolved.contains(r['room']),
      );
      await _save(rows);
      entries
        ..clear()
        ..addAll(rows);
      _schedule();
    }
    _chunkFlight.removeWhere((mid, _) => acks.contains(mid));
  }

  Future<void> _sendPieces() async {
    if (!chunks || !ready) return;
    for (var i = 0; i < entries.length; i++) {
      final row = entries[i];
      if (row['file'] == null || row['out'] != true || row['paused'] == true) {
        continue;
      }
      final count = (row['pieces'] as List).length;
      final done = Set<int>.from(row['done'] as List);
      if (done.length == count) continue;
      final ids = Map<String, String>.from(row['ids'] as Map);
      if (_chunkFlight.values.any(
        (t) => _clock.elapsedMilliseconds - t > 120000,
      )) {
        throw StateError('timeout');
      }
      var changed = false;
      for (int n = 0; n < count && _chunkFlight.length < 4; n++) {
        final key = n.toString();
        if (done.contains(n) || _chunkFlight.containsKey(ids[key])) continue;
        final mid = await _call<String>('briarChunk', {
          'stamp': row['stamp'],
          'data': BriarChunks.frame(row, n),
        });
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(mid) ||
            (ids[key] != null && ids[key] != mid)) {
          throw StateError('identity');
        }
        _chunkFlight[mid] = _clock.elapsedMilliseconds;
        ids[key] = mid;
        changed = true;
      }
      if (changed) await _replace(i, {...entries[i], 'ids': ids});
    }
  }

  bool hasRoomEvent(String room, String kind) =>
      entries.any((e) => e['room'] == room && e['kind'] == kind);
  bool roomOpen(String room) =>
      !hasRoomEvent(room, 'closed') && !hasRoomEvent(room, 'decline');

  bool roomCreator(String room) => entries.any(
    (r) => r['room'] == room && r['kind'] == 'invite' && r['out'] == true,
  );

  int _nextStamp() {
    var t = now();
    for (final r in entries) {
      t = max(t, (r['stamp'] as int? ?? 0) + 1);
      t = max(t, (r['event']?['time'] as int? ?? 0) + 1);
    }
    return t;
  }

  Future<bool> createGroup(
    String name, [
    List<BriarWindow> others = const [],
    String note = '',
  ]) async {
    name = name.trim();
    note = note.trim();
    if (utf8.encode(note).length > 31744) return false;
    final peers = [this, ...others];
    if (name.isEmpty ||
        utf8.encode(name).length > 100 ||
        peers.length > 4 ||
        peers.map((w) => w.slot).toSet().length != peers.length ||
        peers.map((w) => w.author).toSet().length != peers.length ||
        others.any(
          (w) => authorScope.isEmpty || w.authorScope != authorScope,
        )) {
      return false;
    }
    while (peers.any((w) => w._writing && !w.closed)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (peers.any(
      (w) =>
          w.closed ||
          !w.current() ||
          w.author.isEmpty ||
          !w.canQueueGroups ||
          (!w.ready && !w.automatic) ||
          w.entries.length > 251,
    )) {
      return false;
    }
    final rng = Random.secure();
    final salt = List.generate(
      32,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final stamp = peers.map((w) => w._nextStamp()).reduce(max);
    for (final w in peers) {
      w._writing = true;
    }
    final written = <BriarWindow>[];
    try {
      for (final w in peers) {
        await w._replace(-1, {
          'room': salt,
          'salt': salt,
          'kind': 'invite',
          'text': name,
          if (note.isNotEmpty) 'note': note,
          'stamp': stamp,
          'pending': true,
          'out': true,
          if (others.isNotEmpty)
            'cohort': {for (final peer in peers) peer.slot: peer.author},
        });
        written.add(w);
      }
      return true;
    } catch (_) {
      // The store is per pairing. Keep all senders locked during rollback.
      for (final w in written.reversed) {
        final before = w.entries.sublist(0, w.entries.length - 1);
        try {
          await w._save(before);
          w.entries.removeLast();
        } catch (_) {
          // Do not dispatch an invitation of uncertain durability.
          await w.close();
        }
      }
      rethrow;
    } finally {
      for (final w in peers) {
        w._writing = false;
      }
    }
  }

  Map? _cohort(String room) =>
      entries
              .where((r) => r['room'] == room && r['kind'] == 'invite')
              .firstOrNull?['cohort']
          as Map?;
  Map<BriarWindow, String> Function()? pairedWindows;
  Map<BriarWindow, String> participants(String room) {
    final cohort = _cohort(room);
    if (cohort == null) return {};
    final all = pairedWindows?.call() ?? {this: ''};
    return {
      for (final e in all.entries)
        if (cohort[e.key.slot] == e.key.author &&
            e.key.authorScope == authorScope &&
            e.key._cohort(room)?[slot] == author)
          e.key: e.value,
    };
  }

  // Elect one writer for the shared author, preferring the first confirmed
  // membership. A declined or closed invitation must not lock the editor.
  BriarWindow? editor(String room) {
    final cohort = _cohort(room);
    if (cohort == null) return this;
    if (pairedWindows == null) return cohort.keys.first == slot ? this : null;
    final candidates = participants(
      room,
    ).keys.where((w) => w._joined(room)).toList();
    int when(BriarWindow w) =>
        w.entries.firstWhere(
              (r) => r['room'] == room && r['kind'] == 'joinLocal',
            )['stamp']
            as int? ??
        0;
    candidates.sort((a, b) {
      final order = when(a).compareTo(when(b));
      return order == 0 ? a.slot.compareTo(b.slot) : order;
    });
    return candidates.firstOrNull;
  }

  bool primary(String room) => editor(room) == this;
  bool _joined(String room) =>
      roomOpen(room) &&
      entries.any(
        (r) =>
            r['room'] == room &&
            r['kind'] == 'joinLocal' &&
            r['pending'] == false,
      );

  // Copy only records validated on the original authenticated stream. Do
  // not distribute contact-specific invitations, acceptances or direct text.
  Future<void> syncRooms(Iterable<BriarWindow> windows) async {
    if (_writing ||
        closed ||
        !current() ||
        authorScope.isEmpty ||
        !ready ||
        !privateGroups) {
      return;
    }
    _writing = true;
    try {
      final seen = {
        for (final e in entries)
          if (e['mid'] != null) e['mid'],
      };
      final next = List<Map>.of(entries);
      var stamp = _nextStamp();
      for (final invite in entries.where((r) => r['cohort'] is Map)) {
        final room = invite['room'] as String;
        final roster = invite['cohort'] as Map;
        if (!_joined(room) || roster[slot] != author) continue;
        for (final source in windows) {
          if (source == this ||
              source.closed ||
              !source.current() ||
              source.authorScope != authorScope ||
              roster[source.slot] != source.author ||
              source._cohort(room)?[slot] != author ||
              !source._joined(room)) {
            continue;
          }
          // Older persisted posts do not carry the signed predecessor.
          // Keep their original order if an earlier post is still waiting.
          var waitingForPost = false;
          for (final row in source.entries) {
            final e = row['event'];
            if (e is! Map ||
                e['room'] != room ||
                e['wire'] is! String ||
                row['forward'] == true ||
                row['kind'] == 'joinLocal' ||
                row['cancelled'] == true ||
                seen.contains(e['id']) ||
                !{'join', 'post', 'piece'}.contains(e['kind']) ||
                (e['kind'] == 'piece' && !groupFiles)) {
              continue;
            }
            if (next.length >= 256 || next.length - entries.length >= 12) break;
            final previous = e['previous'];
            if ((e['parent'] != null && !seen.contains(e['parent'])) ||
                (previous != null && !seen.contains(previous)) ||
                (waitingForPost && e['kind'] == 'post' && previous == null)) {
              if (e['kind'] == 'post') waitingForPost = true;
              continue;
            }
            final copy = {
              'room': room,
              'kind': e['kind'],
              'mid': e['id'],
              'event': e,
              'stamp': stamp++,
              'text': e['text'] ?? '',
              'parent': ?e['parent'],
              'forward': true,
              'pending': true,
              'out': true,
              'creatorPost': row['out'] == true,
            };
            if (!_withinBudget([...next, copy])) break;
            next.add(copy);
            seen.add(e['id']);
          }
        }
      }
      if (next.length != entries.length) {
        await _save(next);
        entries
          ..clear()
          ..addAll(next);
      }
    } finally {
      _writing = false;
    }
  }

  Future<bool> groupFile(String room, Uint8List data, {String? name}) async {
    while (_writing && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (closed ||
        !current() ||
        !privateGroups ||
        !groupFiles ||
        !_joined(room) ||
        data.isEmpty ||
        data.length > BriarChunks.limit ||
        entries.length + BriarChunks.count(data.length) >= 256) {
      return false;
    }
    _writing = true;
    try {
      final stamp = _nextStamp();
      final file = BriarChunks.outgoing(data, stamp, group: true);
      final next = [
        ...entries,
        for (int i = 0; i < BriarChunks.count(data.length); i++)
          <String, dynamic>{
            'room': room,
            'kind': 'piece',
            'filename': documentName(name),
            'text': '',
            'frame': base64Encode(BriarChunks.frame(file, i)),
            'stamp': stamp + i,
            'pending': true,
            'out': true,
          },
      ];
      if (!_withinBudget(next)) return false;
      await _save(next);
      entries
        ..clear()
        ..addAll(next);
      return true;
    } finally {
      _writing = false;
    }
  }

  bool canLeave(String room) =>
      roomOpen(room) &&
      hasRoomEvent(room, 'joinLocal') &&
      !entries.any((e) => e['room'] == room && e['pending'] == true);

  Future<bool> groupAction(
    String room,
    String kind, [
    String text = '',
    String? parent,
  ]) async {
    while (_writing && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (closed ||
        !current() ||
        !canQueueGroups ||
        !roomOpen(room) ||
        !hasRoomEvent(room, 'invite') ||
        ((kind == 'accept' || kind == 'decline') &&
            entries.any(
              (r) => r['room'] == room && r['kind'] == 'invite' && expired(r),
            )) ||
        entries.length >= 256) {
      return false;
    }
    if (kind == 'post' && !primary(room)) return false;
    if (parent != null &&
        (kind != 'post' ||
            !entries.any(
              (e) =>
                  e['room'] == room &&
                  e['kind'] == 'post' &&
                  e['mid'] == parent &&
                  e['cancelled'] != true &&
                  e['pending'] != true,
            ))) {
      return false;
    }
    if (kind == 'closed') {
      if (!canLeave(room)) return false;
    } else if (kind == 'post') {
      if (!entries.any(
            (e) =>
                e['room'] == room &&
                e['kind'] == 'joinLocal' &&
                e['pending'] == false,
          ) ||
          text.trim().isEmpty ||
          utf8.encode(text).length > 31744) {
        return false;
      }
    } else if (roomCreator(room) ||
        !{'accept', 'decline'}.contains(kind) ||
        hasRoomEvent(room, 'accept')) {
      return false;
    }
    _writing = true;
    try {
      await _queueGroup(room, kind, kind == 'post' ? text : '', parent);
      return true;
    } finally {
      _writing = false;
    }
  }

  Future<void> _queueGroup(
    String room,
    String kind,
    String text, [
    String? parent,
  ]) async {
    final t = _nextStamp();
    final sharedJoin = kind == 'joinLocal' && _cohort(room) != null;
    await _replace(-1, {
      'room': room,
      if (sharedJoin)
        'wireStamp':
            (entries.firstWhere(
                  (r) => r['room'] == room && r['kind'] == 'invite',
                )['stamp']
                as int) +
            1,
      'parent': ?parent,
      'kind': kind,
      'text': text,
      'stamp': t,
      'pending': true,
      'out': true,
    });
  }

  Future<void> _sendGroup(Map row) async {
    final stamp = row['stamp'] as int;
    final result = await _call<Map>('briarGroup', {
      'room': row['salt'] ?? row['room'],
      'parent': ?row['parent'],
      'kind': row['kind'] == 'joinLocal' ? 'join' : row['kind'],
      'stamp': row['forward'] == true
          ? row['event']['time']
          : row['wireStamp'] ?? stamp,
      if (row['forward'] == true) ...{
        'wire': row['event']['wire'],
        'expected': row['mid'],
      },
      'text': row['frame'] ?? row['text'],
      'filename': ?row['filename'],
      'note': ?row['note'],
    });
    final invite = row['kind'] == 'invite';
    final hex = RegExp(r'^[a-f0-9]{64}$');
    if (!hex.hasMatch(result['id'] as String) ||
        !hex.hasMatch(result['room'] as String) ||
        result['parent'] != row['parent'] ||
        (invite &&
            (result['note'] != row['note'] ||
                result['creator'] != true ||
                result['kind'] != 'invite' ||
                result['name'] != row['text'])) ||
        ((!invite || row['mid'] != null) && result['room'] != row['room']) ||
        (row['mid'] != null && result['id'] != row['mid'])) {
      throw StateError('identity');
    }
    await _replace(entries.indexOf(row), {
      ...row,
      'room': result['room'],
      if (row['kind'] == 'piece') 'frame': null,
      'mid': result['id'],
      'event': {...?row['event'] as Map?, ...result},
    });
    _inFlight[stamp] = _clock.elapsedMilliseconds;
  }

  bool _fits(Map row) {
    if (row['parts'] == null && row['file'] == null && row['kind'] != 'piece') {
      return true;
    }
    return _withinBudget([...entries, row]);
  }

  bool _withinBudget(List<Map> rows) {
    var total = 0;
    for (final item in rows) {
      if (item['kind'] == 'piece') {
        total += ((item['frame'] ?? item['event']['frame']) as String).length;
      }
      if (item['file'] != null) total += ((item['size'] as int) + 2) ~/ 3 * 4;
      for (final part in item['parts'] as List? ?? []) {
        total += (part['data'] as String).length;
      }
    }
    return total <= 4 * 1024 * 1024;
  }

  Future<void> _record(String mid, String text, Map state) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(mid) ||
        author.isEmpty ||
        !current() ||
        closed) {
      throw StateError('invalid');
    }
    if (_expired.contains(mid) || entries.any((e) => e['mid'] == mid)) return;
    if (entries.length >= 256) throw StateError('full');
    if (state['event'] case final Map e) {
      if (e['id'] != mid) throw StateError('invalid');
      final duration = e['inviteTimer'] as int?;
      if (duration != null &&
          (e['kind'] != 'invite' ||
              duration < 60000 ||
              duration > 31536000000)) {
        throw StateError('invitation timer');
      }
      final incoming = {
        if (duration != null) 'expires': now() + duration,
        'room': e['room'],
        'kind': e['kind'],
        'event': e,
        'text': e['text'] ?? '',
        'mid': mid,
        'out': false,
      };
      if (!_fits(incoming)) throw StateError('full');
      if (e['kind'] == 'closed' || e['kind'] == 'decline') {
        // Persist closure and cancellations together. A cancelled post is not an ACK.
        final next = <Map>[
          for (final r in entries)
            if (r['room'] != e['room'] || r['kind'] != 'declineContext')
              if (r['room'] == e['room'] && r['pending'] == true)
                {...r, 'pending': false, 'cancelled': true}
              else
                r,
          incoming,
        ];
        await _save(next);
        entries
          ..clear()
          ..addAll(next);
      } else {
        await _replace(-1, incoming);
        if (duration != null) _schedule();
      }
      return;
    }
    final ttl = state['timer'] as int? ?? 0;
    if (ttl != 0 && (ttl < 60000 || ttl > 31536000000)) {
      throw StateError('timer');
    }
    final parts = (state['parts'] as List? ?? []).cast<Map>();
    if (parts.length > 10) throw StateError('parts');
    final ids = {mid};
    for (final part in parts) {
      final id = part['id'];
      if (id is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
          !ids.add(id)) {
        throw StateError('part id');
      }
    }
    final row = {
      'mid': mid,
      'text': text,
      'out': false,
      if (ttl > 0) ...{'timer': ttl, 'expires': now() + ttl},
      if (parts.isNotEmpty)
        'parts': [
          for (final part in parts)
            {
              'id': part['id'],
              'type': part['type'],
              'data': base64Encode(part['data'] as Uint8List),
            },
        ],
    };
    if (!_fits(row)) throw StateError('full');
    await _save([...entries, row]);
    entries.add(row);
    _schedule();
  }

  Future<void> poll() async {
    if (_writing || closed) return;
    _writing = true;
    try {
      final wasActive = canRelay;
      final state = await _call<Map>('briarPoll', {
        'saved': _saved,
        if (_ackThrough > 0) 'ackThrough': _ackThrough,
        if (_rejected) 'rejected': true,
      });
      _rejected = false;
      _saved = '';
      if (!current() || closed) throw StateError('changed');
      unsupported = state['unsupported'] == true;
      if (state['ready'] == true) minor = state['minor'] as int? ?? 0;
      final id = state['author'] as String;
      if (id.isNotEmpty) {
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
            (author.isNotEmpty && author != id)) {
          throw StateError('identity');
        }
        if (author.isEmpty || (!automatic && state['resumable'] == true)) {
          final old = author;
          author = id;
          automatic = state['resumable'] == true;
          try {
            await _save(entries);
          } catch (_) {
            author = old;
            automatic = false;
            rethrow;
          }
        }
      }
      ready = id.isNotEmpty && state['ready'] == true;
      privateGroups = ready && state['privateGroups'] == true;
      groupFiles = privateGroups && state['groupFiles'] == true;
      chunks = ready && state['chunks'] == true;
      _envelopes = ready && state['envelopes'] == true;
      if (!wasActive && canRelay) onRelayReady?.call();
      final acks = (state['acks'] as List? ?? []).whereType<String>().toSet();
      if (id.isNotEmpty) await _commitReceipts(acks);
      final mid = state['mid'] as String;
      if (mid.isNotEmpty) {
        if (state['envelope'] case final Uint8List bytes) {
          final receive = onEnvelope;
          _rejected =
              !canRelay ||
              receive == null ||
              bytes.isEmpty ||
              bytes.length > 14000 ||
              bytes.first != 1 ||
              !await receive(bytes);
          if (_rejected) unsupported = true;
        } else if (state['chunk'] case final Uint8List data) {
          await _receiveChunk(mid, data);
        } else {
          await _record(mid, state['text'] as String, state);
        }
        _saved = mid;
      }
      for (final row in entries) {
        if (row['pending'] == false) _inFlight.remove(row['stamp']);
      }
      if (_inFlight.values.any(
        (t) => _clock.elapsedMilliseconds - t > 120000,
      )) {
        throw StateError('timeout');
      }
      if (state['ended'] == true) ready = false;
      await _sendPieces();
      if (state['ended'] == true && mid.isEmpty) throw StateError('failed');
      if (privateGroups && ready) {
        for (final e in entries.toList()) {
          if (entries.length >= 256) break;
          if (e['kind'] != 'shared' && e['kind'] != 'accept') continue;
          final room = e['room'] as String;
          if (e['kind'] == 'accept') {
            if (roomCreator(room) &&
                roomOpen(room) &&
                !hasRoomEvent(room, 'shared')) {
              await _queueGroup(room, 'shared', '');
            }
            continue;
          }
          if (e['pending'] == true) continue;
          if (roomOpen(room) &&
              hasRoomEvent(room, 'accept') &&
              !hasRoomEvent(room, 'joinLocal')) {
            await _queueGroup(room, 'joinLocal', '');
          }
        }
      }
      if (_offers.isNotEmpty) await _syncHistory(acks);
      if (ready &&
          entries
                  .where(
                    (r) =>
                        r['pending'] == true &&
                        _inFlight.containsKey(r['stamp']),
                  )
                  .length <
              8) {
        for (final row in entries) {
          if (row['pending'] != true || _inFlight.containsKey(row['stamp'])) {
            continue;
          }
          final stamp = row['stamp'] as int;
          if (row['kind'] == 'piece' && !groupFiles) continue;
          if ((row['timer'] != null && minor < 3) ||
              (row['parts'] != null && minor < 1)) {
            continue;
          }
          if (row['room'] case final String room) {
            if (!privateGroups) continue;
            if (!roomOpen(room) &&
                row['kind'] != 'decline' &&
                row['kind'] != 'closed') {
              continue;
            }
            await _sendGroup(row);
            break;
          }
          final part = (row['parts'] as List?)?.single as Map?;
          final key = await _call<String>('briarText', {
            if (row['timer'] != null) 'timer': row['timer'],
            if (part != null) ...{
              'type': part['type'],
              'data': base64Decode(part['data'] as String),
            },
            'text': row['text'],
            'stamp': stamp,
          });
          if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(key) ||
              (row['mid'] != null && row['mid'] != key)) {
            throw StateError('identity');
          }
          if (row['mid'] == null) {
            final index = entries.indexOf(row);
            final rows = List<Map>.of(entries);
            rows[index] = {...row, 'mid': key};
            await _save(rows);
            entries[index] = rows[index];
          }
          _inFlight[stamp] = _clock.elapsedMilliseconds;
          break;
        }
      }
      // Release only the page whose message and file updates were committed.
      _ackThrough = state['ackThrough'] as int? ?? 0;
    } finally {
      _writing = false;
    }
  }

  Future<bool> send(
    String text, {
    int timer = 0,
    Uint8List? bytes,
    String type = 'application/octet-stream',
  }) async {
    if (bytes != null && bytes.length > 32668) {
      if (!chunks ||
          !ready ||
          timer != 0 ||
          text.isNotEmpty ||
          type != 'application/octet-stream' ||
          bytes.length > BriarChunks.limit) {
        return false;
      }
      while (_writing && !closed) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      if (closed || !chunks || !ready || entries.length >= 256) return false;
      _writing = true;
      try {
        final row = BriarChunks.outgoing(bytes, now());
        if (!_fits(row)) return false;
        await _replace(-1, row);
        return true;
      } finally {
        _writing = false;
      }
    }
    if (timer != 0 && (timer < 60000 || timer > 31536000000 || minor < 3)) {
      return false;
    }
    if (bytes != null &&
        (minor < 1 ||
            bytes.isEmpty ||
            bytes.length > 32668 ||
            type.length > 80 ||
            !RegExp(r'^[a-zA-Z0-9.+_-]+/[a-zA-Z0-9.+_-]+$').hasMatch(type))) {
      return false;
    }
    if (closed ||
        author.isEmpty ||
        (text.trim().isEmpty && bytes == null) ||
        utf8.encode(text).length > 30720) {
      return false;
    }
    while (_writing && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (closed || entries.length >= 256 || (!automatic && !ready)) return false;
    _writing = true;
    try {
      var stamp = DateTime.now().millisecondsSinceEpoch;
      for (final r in entries) {
        stamp = max(stamp, (r['stamp'] as int? ?? 0) + 1);
      }
      final row = {
        'stamp': stamp,
        'text': text,
        'out': true,
        'pending': true,
        if (timer > 0) 'timer': timer,
        if (bytes != null)
          'parts': [
            {'type': type, 'data': base64Encode(bytes)},
          ],
      };
      if (!_fits(row)) return false;
      await _save([...entries, row]);
      entries.add(row);
      return true;
    } finally {
      _writing = false;
    }
  }
}
