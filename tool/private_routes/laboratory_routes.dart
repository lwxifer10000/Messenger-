import 'dart:typed_data' show BytesBuilder;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:ripplo/routing/private_routes.dart';

/// A short-lived pairing with the user's own loopback companion. Only
/// already-sealed packets may cross this interface. No discovery or DNS.
class LaboratoryRoutes extends PrivateRoutes {
  LaboratoryRoutes._(this._pin, this._token, this.routes);
  final String _pin, _token;
  @override
  final List<PrivateRoute> routes;
  static final _hex = RegExp(r'^[0-9a-f]{64}$');
  static LaboratoryRoutes parse(String code) {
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
    return LaboratoryRoutes._(parts[1], parts[2], List.unmodifiable(routes));
  }

  @override
  bool sameMailbox(PrivateRoutes other) =>
      other is LaboratoryRoutes && other._token == _token;
  final _sockets = <SecureSocket>{};
  @override
  void close() {
    super.close();
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
    _sockets.clear();
  }

  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    if (closed || !current() || !routes.contains(route)) {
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
      if (cert == null || !pinned(cert) || closed || !current()) {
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
        if (closed ||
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
}
