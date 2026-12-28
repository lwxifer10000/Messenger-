import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'package:iroh_flutter/iroh_flutter.dart';


/// Bind the endpoint id through an authenticated contact channel first.
/// A relay, IP address or unverified caller cannot supply the expected id.
final class IrohLink {
  static const protocol = 'messenger/call/192';
  static const maxBytes = 60030;
  final Connection _connection;
  final bool Function() _allowed;
  bool _closed = false;
  bool _reading = false;
  int _pending = 0;

  IrohLink(this._connection, EndpointId expected, this._allowed) {
    if (_connection.remoteId != expected ||
        String.fromCharCodes(_connection.alpn) != protocol ||
        !_allowed()) {
      close();
      throw StateError('Unverified or disallowed Iroh connection');
    }
    unawaited(_connection.closed().then<void>((_) => _closed = true,
        onError: (Object _) { _closed = true; }));
  }

  bool get connected => !_closed && _allowed();

  void close() {
    if (_closed) return;
    _closed = true;
    _connection.close();
  }

  Future<bool> send(Uint8List sealed) async {
    if (_pending >= 6 || !connected || sealed.isEmpty || sealed.length > maxBytes) return false;
    try {
      _pending++;
      final stream = await _connection.openUni().timeout(const Duration(seconds: 8));
      if (!connected) {
        close();
        return false;
      }
      await stream.writeAll(sealed).timeout(const Duration(seconds: 12));
      await stream.finish();
      return connected;
    } catch (_) {
      close();
      return false;
    } finally { _pending--; }
  }

  Future<void> listen(Future<void> Function(Uint8List) receive) async {
    if (_reading) throw StateError('Receiver already running');
    _reading = true;
    try {
      while (connected) {
        final stream = await _connection.acceptUni();
        if (!connected) return;
        final data = await stream.readToEnd(maxBytes).timeout(const Duration(seconds: 12));
        if (!connected || data.isEmpty) return;
        await receive(data);
      }
    } finally {
      close();
    }
  }
}

/// Ephemeral endpoints. Only the authenticated SMP dispatcher can supply an
/// address. Require an echo of this session's endpoint before dialing.
final class IrohSession {
  IrohSession(this.permitted, this.post, this.receive, this.changed);
  final bool Function() permitted;
  final Future<void> Function(Map<String, Object?>) post;
  final Future<void> Function(IrohLink, Uint8List) receive;
  final void Function() changed;
  static Future<void>? _init;
  Endpoint? _endpoint;
  IrohLink? link;
  bool closed = false;
  bool _connecting = false;
  final _answers = <String>{};
  Timer? _timer;
  bool get allowed => !closed && permitted();

  void close() {
    if (closed) return;
    closed = true;
    _timer?.cancel();
    link?.close();
    final ep = _endpoint;
    if (ep != null) unawaited(_shutdown(ep));
    changed();
  }

  Future<void> _shutdown(Endpoint ep) async {
    try {
      await ep.close();
    } catch (_) {
      // The socket may already have been dropped on handover.
    }
  }

  Future<void> start() async {
    _timer = Timer(const Duration(seconds: 10), close);
    try {
      await (_init ??= Iroh.init());
      if (!allowed) return close();
      final ep = await Endpoint.bind(
        relayMode: RelayMode.disabled,
        alpns: [IrohLink.protocol.codeUnits],
      );
      if (!allowed) {
        await _shutdown(ep);
        return close();
      }
      _endpoint = ep;
      for (var i = 0; i < 10 && allowed && !_connecting; i++) {
        if (ep.addr.ipAddrs.any(publicSocket)) {
          await _announce(ep, null);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (!_connecting) close();
    } catch (_) {
      close();
    }
  }

  Future<void> _announce(Endpoint ep, String? echo) async {
    final addr = ep.addr;
    if (!allowed || addr.ipAddrs.isEmpty || addr.relayUrls.isNotEmpty) {
      return close();
    }
    final ips = addr.ipAddrs.where(publicSocket).take(16).toList();
    if (ips.isEmpty) return close();
    await post({

      'addr': base64Encode(EndpointAddr(ep.id, ipAddrs: ips).encode()),
      'at': DateTime.now().millisecondsSinceEpoch,
      'echo': ?echo,
    });
  }

  static bool publicSocket(String socket) {
    final at = socket.lastIndexOf(':');
    if (at <= 0 || socket.contains('%')) return false;
    final port = int.tryParse(socket.substring(at + 1));
    if (port == null || port < 1024 || port > 65535) return false;
    var host = socket.substring(0, at);
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final ip = InternetAddress.tryParse(host);
    if (ip == null || ip.isLoopback || ip.isMulticast || ip.isLinkLocal) return false;
    final b = ip.rawAddress;
    if (b.length == 16) {
      final a = b[0] * 256 + b[1], n = b[2] * 256 + b[3];
      return a >= 0x2000 && a < 0x4000 && a != 0x2002 && a != 0x3ffe &&
          !(a == 0x2001 && (n <= 0x1ff || n == 0xdb8)) &&
          !(a == 0x3fff && n < 0x1000);
    }
    return b[0] > 0 && b[0] < 224 && b[0] != 10 && b[3] != 255 &&
        !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
        !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
        !(b[0] == 192 && (b[1] == 168 || b[1] == 0 || b[1] == 88)) &&
        !(b[0] == 198 && (b[1] == 18 || b[1] == 19 || b[1] == 51)) &&
        !(b[0] == 203 && b[1] == 0 && b[2] == 113);
  }

  Future<void> input(Map body) async {
    final ep = _endpoint;
    final encoded = body['addr'];
    final at = body['at'];
    if (ep == null || !allowed || _connecting || encoded is! String ||
        encoded.length > 1024 || at is! int ||
        (DateTime.now().millisecondsSinceEpoch - at).abs() > 60000) {
      return;
    }
    try {
      final remote = EndpointAddr.decode(base64Decode(encoded));
      final mine = ep.id.toZ32();
      final other = remote.id.toZ32();
      if (mine == other || remote.relayUrls.isNotEmpty ||
          remote.ipAddrs.length > 16) {
        return;
      }
      final ips = remote.ipAddrs.where(publicSocket).toList();
      if (ips.isEmpty) return;
      final echo = body['echo'];
      if (echo != null && echo != mine) return;
      if (_answers.length < 3 && _answers.add(other)) {
        await _announce(ep, other);
      }
      if (!allowed || echo != mine || _connecting) return;
      _connecting = true;
      final connection = mine.compareTo(other) < 0
          ? await ep.connect(
              EndpointAddr(remote.id, ipAddrs: ips),
              IrohLink.protocol.codeUnits,
            )
          : await ep.accept();
      if (connection == null) return close();
      final verified = IrohLink(connection, remote.id, () => allowed);
      link = verified;
      _timer?.cancel();

      changed();
      await verified.listen((bytes) => receive(verified, bytes));
      close();
    } catch (_) {
      if (_connecting) close();
    }
  }
}
