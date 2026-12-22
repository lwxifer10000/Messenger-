import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

enum PrivateRoute { session, briar, nostr }

/// A short-lived pairing with the user's own loopback companion. Only
/// already-sealed packets may cross this interface. No discovery or DNS.
class PrivateRoutes {
  PrivateRoutes._(this._pin, this._token, this.routes);
  final String _pin, _token;
  final List<PrivateRoute> routes;
  static final _hex = RegExp(r'^[0-9a-f]{64}$');
  static PrivateRoutes parse(String code) {
    final parts = code.trim().split('/');
    if (parts.length != 4 ||
        parts.first != 'mr1' ||
        !_hex.hasMatch(parts[1]) ||
        !_hex.hasMatch(parts[2])) {
      throw const FormatException('pairing');
    }
    final names = parts.last.split(',');
    final routes = PrivateRoute.values
        .where((r) => names.contains(r.name))
        .toList();
    if (routes.length != names.length) throw const FormatException('routes');
    return PrivateRoutes._(parts[1], parts[2], List.unmodifiable(routes));
  }

  bool sameMailbox(PrivateRoutes other) => other._token == _token;
  final _sockets = <SecureSocket>{};
  bool _closed = false;
  void close() {
    _closed = true;
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
    _sockets.clear();
  }

  Future<Map> _rpc(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    if (_closed || !current() || !routes.contains(route)) {
      throw const SocketException('disabled');
    }
    bool pinned(X509Certificate cert) =>
        sha256.convert(cert.der).toString() == _pin;
    final socket = await SecureSocket.connect(
      InternetAddress.loopbackIPv4,
      18754,
      context: SecurityContext(withTrustedRoots: false),
      onBadCertificate: pinned,
      timeout: const Duration(seconds: 3),
    );
    _sockets.add(socket);
    try {
      final cert = socket.peerCertificate;
      if (cert == null || !pinned(cert) || _closed || !current()) {
        throw const SocketException('route changed');
      }
      socket.writeln(jsonEncode([_token, route.name, action, data]));
      final deadline = Timer(const Duration(seconds: 18), socket.destroy);
      try {
        final bytes = BytesBuilder();
        await for (final chunk in socket) {
          if (bytes.length + chunk.length > 65536) {
            throw const FormatException('response limit');
          }
          bytes.add(chunk);
          if (chunk.contains(10)) break;
        }
        final response = jsonDecode(utf8.decode(bytes.takeBytes()));
        if (_closed ||
            !current() ||
            response is! Map ||
            response['ok'] != true) {
          throw const SocketException('unavailable');
        }
        return response;
      } finally {
        deadline.cancel();
      }
    } finally {
      socket.destroy();
      _sockets.remove(socket);
    }
  }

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
        await _rpc(route, 'send', base64Encode(packet), current);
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
    final result = await _rpc(route, 'read', '', current);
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
        await _rpc(
          route,
          accepted ? 'consume' : 'defer',
          sha256.convert(bytes).toString(),
          current,
        );
      }
    }
  }
}
