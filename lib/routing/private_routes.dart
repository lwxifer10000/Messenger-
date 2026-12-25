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

/// Tor is opt-in and only available in Maximum Privacy. Never use a
/// previously paired direct route while waiting for Tor to bootstrap.
bool privateTransportAllowed({
  required bool maximum,
  required bool torSmp,
  required bool onion,
  required bool ready,
  required bool viaTor,
}) => viaTor ? maximum && torSmp && onion && ready : !maximum && !torSmp;

/// Transport-independent scheduling for sealed Messenger frames.
abstract class PrivateRoutes {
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
      _inbox.complete(
        _clock.elapsedMilliseconds,
        background: _background,
        active: false,
      );
    }
  }

  void wakeNostr() {
    if (!routes.contains(PrivateRoute.nostr)) return;
    _inbox.wake();
    if (_readFailures == 0) pollAt = 0;
  }

  bool polling = false;
  int _readFailures = 0;
  void endPoll(bool online) {
    polling = false;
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
  }

  int pollAt = 0;
  bool beginPoll(bool background) {
    if (_closed || polling || _clock.elapsedMilliseconds < pollAt) return false;
    if (!routes.any(due)) return false;
    _background = background;
    polling = true;
    pollAt = _clock.elapsedMilliseconds + (background ? 60000 : 15000);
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
        if (route == PrivateRoute.nostr && reply == null) wakeNostr();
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
    final result = await exchange(route, 'read', '', current);
    final packets = result['packets'];
    if (packets is! List || packets.length > 8) {
      throw const FormatException('batch');
    }
    if (route == PrivateRoute.nostr && current()) {
      _inbox.complete(
        _clock.elapsedMilliseconds,
        background: _background,
        active: packets.isNotEmpty,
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
      final accepted = await receive(bytes);
      if (current() && !_closed) {
        await exchange(
          route,
          accepted ? 'consume' : 'defer',
          sha256.convert(bytes).toString(),
          current,
        );
      }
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
        .timeout(Duration(seconds: listen ? 125 : 60));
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

  static Future<NativeNostr> pair(
    String slot,
    PrivateRoute route,
    String own,
    String peer,
    String ip, {
    bool tor = false,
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
    bool authenticate,
  ) async {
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
    return NativeNostr._(handle, peer);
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
    if (action == 'read' && result is List && result.length <= 8) {
      final packets = <String>[];
      for (final bytes in result) {
        if (bytes is! Uint8List ||
            bytes.isEmpty ||
            bytes.length > 14000 ||
            bytes.first != 1) {
          throw const FormatException('frame');
        }
        packets.add(base64Encode(bytes));
      }
      return {'packets': packets};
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
  NativeRouteSet(NativeNostr first) {
    add(first);
  }
  bool get viaTor =>
      _links.length == 1 && _links[PrivateRoute.briar]?.viaTor == true;
  void add(NativeNostr link) {
    if (_links.isNotEmpty && viaTor != link.viaTor) {
      throw StateError('transport policy');
    }
    if (closed || _links.containsKey(link.kind)) {
      throw StateError('already configured');
    }
    _links[link.kind] = link;
    wakeNostr();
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
  String author = '', _saved = '';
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
    _reconnect = automatic && connected;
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
        if (r['out'] == false) _expired.add(r['mid'] as String);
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
    if (generation != _networkGeneration && automatic) {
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
    author = prior['author'] as String? ?? '';
    entries.addAll((prior['entries'] as List? ?? []).cast<Map>());
    automatic = author.isNotEmpty && prior['auto'] == true;
    minor = prior['minor'] as int? ?? 0;
    _expired.addAll((prior['expired'] as List? ?? []).cast<String>());
    await purge();
    _schedule();
  }

  Future<void> start(String own, String peer, bool listen) async {
    await restore();
    await _attach(own, peer, listen, false);
  }

  Future<void> _attach(
    String own,
    String peer,
    bool listen,
    bool resume,
  ) async {
    _handle = await _call<String>('briarStart', {
      'own': own,
      'peer': peer,
      'listen': listen,
      'resume': resume,
      'expected': author,
      'history': [
        for (final row in entries)
          if (row['event'] != null) row['event'],
      ],
      'known': [
        ..._expired.take(256),
        if (author.isNotEmpty)
          for (final row in entries)
            if (row['out'] == false && row['mid'] is String) row['mid'],
      ],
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
    retries.clear();
    _chunkFlight.clear();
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

  Future<void> _sendPieces(Set<dynamic> acks) async {
    // Commit acknowledgements for every file before any socket write can fail.
    for (var i = 0; i < entries.length; i++) {
      final row = entries[i];
      if (row['file'] == null || row['out'] != true) continue;
      final ids = Map<String, String>.from(row['ids'] as Map);
      final done = Set<int>.from(row['done'] as List);
      final before = done.length;
      for (final entry in ids.entries) {
        if (acks.contains(entry.value)) {
          done.add(int.parse(entry.key));
          _chunkFlight.remove(entry.value);
        }
      }
      if (done.length != before) {
        await _replace(i, {...row, 'done': done.toList()});
      }
    }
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

  Future<bool> groupAction(String room, String kind, [String text = '']) async {
    while (_writing && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (closed ||
        !current() ||
        !roomOpen(room) ||
        !hasRoomEvent(room, 'invite') ||
        entries.length >= 256) {
      return false;
    }
    if (kind == 'post') {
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
    } else if (!{'accept', 'decline'}.contains(kind) ||
        hasRoomEvent(room, 'accept')) {
      return false;
    }
    _writing = true;
    try {
      await _queueGroup(room, kind, text);
      return true;
    } finally {
      _writing = false;
    }
  }

  Future<void> _queueGroup(String room, String kind, String text) async {
    var t = now();
    for (final r in entries) {
      t = max(t, (r['stamp'] as int? ?? 0) + 1);
      t = max(t, (r['event']?['time'] as int? ?? 0) + 1);
    }
    await _replace(-1, {
      'room': room,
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
      'room': row['room'],
      'kind': row['kind'] == 'joinLocal' ? 'join' : row['kind'],
      'stamp': stamp,
      'text': row['text'],
    });
    if (result['room'] != row['room'] ||
        (row['mid'] != null && result['id'] != row['mid'])) {
      throw StateError('identity');
    }
    await _replace(entries.indexOf(row), {
      ...row,
      'mid': result['id'],
      'event': result,
    });
    _inFlight[stamp] = _clock.elapsedMilliseconds;
  }

  bool _fits(Map row) {
    if (row['parts'] == null && row['file'] == null) return true;
    var total = 0;
    for (final item in [...entries, row]) {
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
      await _replace(-1, {
        'room': e['room'],
        'kind': e['kind'],
        'event': e,
        'text': e['text'] ?? '',
        'mid': mid,
        'out': false,
      });
      return;
    }
    final ttl = state['timer'] as int? ?? 0;
    if (ttl != 0 && (ttl < 60000 || ttl > 31536000000)) {
      throw StateError('timer');
    }
    final parts = (state['parts'] as List? ?? []).cast<Map>();
    if (parts.length > 10) throw StateError('parts');
    final row = {
      'mid': mid,
      'text': text,
      'out': false,
      if (ttl > 0) ...{'timer': ttl, 'expires': now() + ttl},
      if (parts.isNotEmpty)
        'parts': [
          for (final part in parts)
            {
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
      chunks = ready && state['chunks'] == true;
      _envelopes = ready && state['envelopes'] == true;
      if (!wasActive && canRelay) onRelayReady?.call();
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
      final acks = (state['acks'] as List? ?? []).toSet();
      if (acks.isNotEmpty &&
          entries.any((r) => r['pending'] == true && acks.contains(r['mid']))) {
        final rows = [
          for (final r in entries)
            if (r['pending'] == true && acks.contains(r['mid']))
              {
                ...r,
                'pending': false,
                if (r['timer'] is int) 'expires': now() + (r['timer'] as int),
              }
            else
              r,
        ];
        await _save(rows);
        entries
          ..clear()
          ..addAll(rows);
        _schedule();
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
      await _sendPieces(acks);
      if (state['ended'] == true && mid.isEmpty) throw StateError('failed');
      if (ready) {
        for (final e in entries.toList()) {
          if (e['kind'] != 'shared') continue;
          final room = e['room'] as String;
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
          if ((row['timer'] != null && minor < 3) ||
              (row['parts'] != null && minor < 1)) {
            continue;
          }
          if (row['room'] case final String room) {
            if (!roomOpen(room) && row['kind'] != 'decline') continue;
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
