import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails;
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'dart:math';

import 'package:crypto/crypto.dart';

enum PrivateRoute { session, briar, nostr }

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
    if (tor && route != PrivateRoute.briar) {
      throw const FormatException('route');
    }
    if (route == PrivateRoute.nostr) return publicKey(slot);
    final value = await _peers.invokeMethod<String>('public', {
      'slot': slot,
      'route': route.name,
      'tor': tor,
    });
    if (value == null || !_validPeer(route, value, tor)) {
      throw const FormatException('identity');
    }
    return value;
  }

  static bool _validPeer(PrivateRoute route, String value, bool tor) =>
      route == PrivateRoute.session
      ? RegExp(r'^05[a-f0-9]{64}$').hasMatch(value)
      : RegExp(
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
    if (route == PrivateRoute.nostr ||
        (tor && (ip.isNotEmpty || route != PrivateRoute.briar)) ||
        (route == PrivateRoute.session &&
            ip.isNotEmpty &&
            !RegExp(r'^[a-f0-9]{64}:[a-f0-9]{64}$').hasMatch(ip) &&
            !RegExp(r'^https://[^?#@ ]+#[a-f0-9]{64}$').hasMatch(ip)) ||
        !_validPeer(route, own, tor) ||
        !_validPeer(route, peer, tor) ||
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
      if (route == PrivateRoute.session) 'guard': ip else 'ip': ip,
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
    final url = Uri.tryParse(relay);
    if (!_key.hasMatch(slot) ||
        !_key.hasMatch(own) ||
        !_key.hasMatch(peer) ||
        peer == own ||
        relay.length > 512 ||
        url == null ||
        url.scheme != 'wss' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      throw const FormatException('address');
    }
    final handle = await _nostr.invokeMethod<String>('open', {
      'slot': slot,
      'own': own,
      'relay': relay,
      'peer': peer,
      'auth': authenticate,
    });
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
        .timeout(
          Duration(seconds: viaTor || kind == PrivateRoute.session ? 60 : 20),
        );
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
  }

  @override
  List<PrivateRoute> get routes => [
    PrivateRoute.briar,
    PrivateRoute.session,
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
