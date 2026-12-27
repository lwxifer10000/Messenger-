import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Hmac, sha256;

import '../crypto/database_vault.dart';
import '../util/byte_encoding.dart';

abstract interface class SealedLink {
  bool get connected;
  Future<bool> send(Uint8List sealed);
}

/// One invitation, one contact, one connection. No hostname resolution,
/// discovery, forwarding, STUN, TURN or third-party signalling.
class DirectPeer implements SealedLink {
  DirectPeer({
    required this.authorized,
    required this.receive,
    required this.changed,
  });
  final bool Function() authorized;
  final Future<void> Function(Uint8List) receive;
  final void Function() changed;
  static const lifetime = Duration(minutes: 5);
  static const _prefix = 'MP1.';
  static const _limit = 128 * 1024;
  static final _context = utf8('Messenger/direct/v1');
  ServerSocket? _listener;
  final _pending = <Socket>{};
  Socket? _active;
  Timer? _timer;
  bool _closed = false;
  bool _started = false;
  @override
  bool get connected => _active != null && !_closed && authorized();
  bool cellular = false;
  bool get closed => _closed;

  // A change of default network does not imply that a secondary socket
  // has gone away. Only retire endpoints that lost their bound address.
  InternetAddress? get boundAddress => _active?.address ?? _listener?.address;

  static bool suitable(InternetAddress ip) {
    final b = ip.rawAddress;
    if (ip.isLoopback ||
        ip.isLinkLocal ||
        ip.isMulticast ||
        b.every((v) => v == 0)) {
      return false;
    }
    if (b.length == 4) return b.first > 0 && b.first < 224 && b.first != 127;
    return (b.first & 0xe0) == 0x20 || (b.first & 0xfe) == 0xfc;
  }

  static final _data = RegExp(
    r'^(?:v4-)?(?:rmnet|ccmni|pdp|wwan|r_rmnet|usb_modem|ccinet|cellular)',
  );
  static bool _allowedInterface(String name) =>
      !Platform.isAndroid ||
      _data.hasMatch(name) ||
      RegExp(r'^(?:v4-)?(?:wlan|swlan|wifi|p2p|ap[0-9])').hasMatch(name);
  static Future<List<InternetAddress>> addresses() async =>
      (await endpoints()).map((e) => e.ip).toList();

  static Future<List<({InternetAddress ip, bool mobile})>> endpoints() async {
    final result = [
      for (final i in await NetworkInterface.list())
        for (final a in i.addresses)
          if (_allowedInterface(i.name) && suitable(a))
            (ip: a, mobile: _data.hasMatch(i.name)),
    ];
    int rank(({InternetAddress ip, bool mobile}) e) =>
        (e.mobile ? 2 : 0) + (e.ip.type == InternetAddressType.IPv4 ? 0 : 1);
    result.sort((a, b) => rank(a).compareTo(rank(b)));
    return result;
  }

  static bool privateAddress(InternetAddress ip) {
    final b = ip.rawAddress;
    if (b.length == 16) return (b.first & 0xfe) == 0xfc;
    return b[0] == 10 ||
        b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
        b[0] == 192 && b[1] == 168 ||
        b[0] == 100 && b[1] >= 64 && b[1] <= 127;
  }

  void _start() {
    if (_started || _closed || !authorized()) throw StateError('inactive');
    _started = true;
    _timer = Timer(lifetime, close);
  }

  Future<String> invite(InternetAddress ip, Uint8List key) async {
    _start();
    try {
      if (!suitable(ip)) throw const FormatException();
      final server = await ServerSocket.bind(ip, 0, backlog: 4);
      if (_closed || !authorized()) {
        await server.close();
        throw StateError('cancelled');
      }
      _listener = server;
      final secret = random(32);
      server.listen((socket) {
        if (_closed ||
            _active != null ||
            _pending.length >= 4 ||
            !authorized()) {
          socket.destroy();
          return;
        }
        unawaited(_attach(socket, secret, true));
      }, onError: (_) => close());
      final nonce = random(12);
      final desc = utf8(
        jsonEncode([
          b64url(ip.rawAddress),
          server.port,
          DateTime.now().add(lifetime).millisecondsSinceEpoch,
          b64url(secret),
        ]),
      );
      final ticket = await gcmSeal(key, nonce, _context, desc);
      if (_closed || !authorized()) throw StateError('cancelled');
      return _prefix + b64url(concat([nonce, ticket]));
    } catch (_) {
      close();
      rethrow;
    }
  }

  Future<void> join(String token, Uint8List key) async {
    _start();
    try {
      if (!token.startsWith(_prefix) || token.length > 512) {
        throw const FormatException();
      }
      final bytes = unb64url(token.substring(_prefix.length));
      final data = jsonDecode(
        unutf8(
          await gcmOpen(key, bytes.sublist(0, 12), _context, bytes.sublist(12)),
        ),
      );
      if (data case [String raw, int port, int until, String credential]) {
        final ip = InternetAddress.fromRawAddress(unb64url(raw));
        final secret = unb64url(credential);
        final left = until - DateTime.now().millisecondsSinceEpoch;
        if (!suitable(ip) ||
            port < 1024 ||
            port > 65535 ||
            secret.length != 32 ||
            left <= 0 ||
            left > lifetime.inMilliseconds + 60000) {
          throw const FormatException();
        }
        if (_closed || !authorized()) throw StateError('cancelled');
        final socket = await Socket.connect(
          ip,
          port,
          timeout: const Duration(seconds: 10),
        );
        if (await _attach(socket, secret, false)) return;
      }
      throw const FormatException();
    } catch (_) {
      close();
      rethrow;
    }
  }

  // Both ends contribute a fresh challenge. No Signal record is processed
  // before proof of possession of the invitation secret in both directions.
  Future<bool> _attach(Socket socket, Uint8List secret, bool host) async {
    if (_closed || !authorized()) {
      socket.destroy();
      return false;
    }
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    _pending.add(socket);
    final timeout = Timer(const Duration(seconds: 10), socket.destroy);
    final input = StreamIterator(_frames(socket));
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      final nonce = random(32);
      _write(socket, nonce);
      if (!await input.moveNext() || input.current.length != 32) {
        throw const FormatException();
      }
      final other = input.current;
      final transcript = host ? [nonce, other] : [other, nonce];
      Uint8List proof(bool role) => Uint8List.fromList(
        Hmac(sha256, secret)
            .convert(
              concat([
                _context,
                [role ? 1 : 0],
                ...transcript,
              ]),
            )
            .bytes,
      );
      _write(socket, proof(host));
      if (!await input.moveNext() || !equal(input.current, proof(!host))) {
        throw const FormatException();
      }
      if (_closed || !authorized() || _active != null) {
        throw StateError('cancelled');
      }
      final interfaces = await NetworkInterface.list();
      final local = interfaces
          .where((i) => i.addresses.contains(socket.address))
          .firstOrNull;
      if (_closed ||
          _active != null ||
          !authorized() ||
          local == null ||
          !_allowedInterface(local.name)) {
        throw StateError('network');
      }
      cellular = _data.hasMatch(local.name);
      _pending.remove(socket);
      _active = socket;
      _timer?.cancel();
      unawaited(_listener?.close());
      _listener = null;
      for (final stale in _pending.toList()) {
        stale.destroy();
      }
      unawaited(_read(input));
      changed();
      return true;
    } catch (_) {
      socket.destroy();
      await input.cancel();
      return false;
    } finally {
      timeout.cancel();
      _pending.remove(socket);
    }
  }

  static Stream<Uint8List> _frames(Socket socket) async* {
    final header = Uint8List(4);
    Uint8List? frame;
    var used = 0;
    await for (final bytes in socket) {
      var pos = 0;
      while (pos < bytes.length) {
        final buffer = frame ?? header;
        final n = (buffer.length - used).clamp(0, bytes.length - pos);
        buffer.setRange(used, used + n, bytes, pos);
        pos += n;
        used += n;
        if (used != buffer.length) continue;
        used = 0;
        if (frame == null) {
          final size = readU32(header, 0);
          if (size < 1 || size > _limit) throw const FormatException();
          frame = Uint8List(size);
        } else {
          yield frame;
          frame = null;
        }
      }
    }
  }

  static void _write(Socket socket, Uint8List data) =>
      socket.add(concat([u32(data.length), data]));
  Future<void> _read(StreamIterator<Uint8List> input) async {
    try {
      while (await input.moveNext()) {
        final frame = input.current;
        if (!connected || frame.first != 1) break;
        await receive(frame);
      }
    } catch (_) {
      /* The persistent outbox handles reconnection. */
    } finally {
      close();
      await input.cancel();
    }
  }

  // Socket.flush owns the sink until it completes. Serialize concurrent
  // group messages, chunks and acknowledgements for this single peer.
  Future<void> _writes = Future.value();
  @override
  Future<bool> send(Uint8List sealed) {
    final result = _writes.then((_) => _send(sealed));
    _writes = result.then<void>((_) {});
    return result;
  }

  Future<bool> _send(Uint8List sealed) async {
    if (!connected ||
        sealed.isEmpty ||
        sealed.length > _limit ||
        sealed.first != 1) {
      return false;
    }
    try {
      final socket = _active!;
      _write(socket, sealed);
      await socket.flush().timeout(const Duration(seconds: 10));
      return connected;
    } catch (_) {
      close();
      return false;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    unawaited(_listener?.close());
    _active?.destroy();
    _active = null;
    for (final s in _pending.toList()) {
      s.destroy();
    }
    changed();
  }
}

Iterable<String> messagePaths({
  bool relay = false,
  required bool wifiPeer,
  required bool mobilePeer,
  required bool localWifi,
  required bool bluetooth,
  required bool radio,
  required bool radioOnly,
}) sync* {
  if (!radioOnly) {
    if (wifiPeer) yield 'p2pWifi';
    if (localWifi) yield 'localWifi';
    if (mobilePeer) yield 'p2pMobile';
    if (relay) yield 'mqttRelay';
    if (bluetooth) yield 'bluetooth';
  }
  if (radio) yield 'meshtastic';
}
