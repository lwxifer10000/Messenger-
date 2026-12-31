import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import '../crypto/call_frame_encryption.dart' show frameTag;
import '../util/byte_encoding.dart' show random, equal;
import 'tor.dart';

abstract interface class AudioOnionControl {
  Future<int?> poll();
  Future<String?> publish(int port);
  Future<void> remove(String id);
}

class NativeAudioControl implements AudioOnionControl {
  static const _control = MethodChannel('messenger/tor');
  @override
  Future<int?> poll() => const AndroidTor().poll();
  @override
  Future<String?> publish(int port) =>
      _control.invokeMethod<String>('audioPublish', port);
  @override
  Future<void> remove(String id) =>
      _control.invokeMethod<void>('audioRemove', id);
}

// Exact reads preserve excess bytes across SOCKS, handshake and media records.
class _Wire {
  _Wire(this.socket) : input = StreamIterator(socket);
  final Socket socket;
  final StreamIterator<Uint8List> input;
  Uint8List rest = Uint8List(0);
  Future<Uint8List> take(int n) async {
    final out = Uint8List(n);
    var offset = 0;
    while (offset < n) {
      if (rest.isEmpty) {
        if (!await input.moveNext()) throw const SocketException('EOF');
        rest = input.current;
      }
      final count = rest.length.clamp(0, n - offset);
      out.setRange(offset, offset + count, rest);
      rest = Uint8List.sublistView(rest, count);
      offset += count;
    }
    return out;
  }

  Future<void> connect(String id) async {
    socket.add([5, 1, 0]);
    if (!equal(await take(2), Uint8List.fromList([5, 0]))) {
      throw const FormatException();
    }
    final name = ascii.encode('$id.onion');
    socket.add([5, 1, 0, 3, name.length, ...name, 1, 187]);
    final reply = await take(4);
    if (reply[0] != 5 || reply[1] != 0 || reply[2] != 0) {
      throw const FormatException();
    }
    final n = switch (reply[3]) {
      1 => 4,
      3 => (await take(1)).first,
      4 => 16,
      _ => throw const FormatException(),
    };
    await take(n + 2);
  }

  // The token is sent only in the Signal-authenticated call envelope.
  Future<void> authenticate(Uint8List token, bool host) async {
    final challenge = random(32);
    socket.add(challenge);
    final peer = await take(32);
    Uint8List proof(int role, Uint8List a, Uint8List b) =>
        Uint8List.fromList(Hmac(sha256, token).convert([role, ...a, ...b]).bytes);
    socket.add(proof(host ? 1 : 0, challenge, peer));
    if (!equal(await take(32), proof(host ? 0 : 1, peer, challenge))) {
      throw const FormatException();
    }
  }
}

class OnionAudio {
  OnionAudio(this.control, this.allowed, this.opened, this.packet, this.lost,
      {this.video = false, this.feedback = false, this.group = false, this.receiptLimit = 4});
  final bool video, feedback, group;
  bool get writable => _live && _wire != null && !_writing;
  bool _size(int n) => group ? n >= 47 && n <= 61000 : (feedback && n == 17) ||
      (video ? n >= 31 && n <= 60030 : n >= 29 && n <= 4096);
  bool _valid(Uint8List data) => _size(data.length) &&
      (group ? data.first == 7 && data[1] == frameTag :
      data.length == 17 ? data.first == 5 :
      video ? data.first == 4 && data[1] == frameTag : data.first == frameTag);
  final AudioOnionControl control;
  final bool Function() allowed;
  final void Function() opened, lost;
  final void Function(Uint8List) packet;
  static final _id = RegExp(r'^[a-z2-7]{56}$');
  static bool validOffer(Object? id, Object? key) =>
      id is String && _id.hasMatch(id) && _token(key) != null;

  static Uint8List? _token(Object? key) {
    if (key is! String || key.length != 44) return null;
    try {
      final token = base64Decode(key);
      return token.length == 32 ? token : null;
    } on FormatException {
      return null;
    }
  }
  ServerSocket? _server;
  final _sockets = <Socket>{};
  String? _published;
  _Wire? _wire;
  bool _closed = false, _started = false, _writing = false;
  bool get _live => !_closed && allowed();

  Future<int?> _bootstrap() async {
    for (var i = 0; i < (group ? 65 : 67) && _live; i++) {
      try {
        final port = await control.poll();
        if (port != null && port > 0 && port <= 65535) return port;
      } catch (_) {}
      await Future<void>.delayed(Duration(milliseconds: group ? 650 : i == 0 ? 150 : i == 1 ? 300 : i == 2 ? 500 : 650));
    }
    return null;
  }

  Future<void> host(Future<void> Function(String, String) announce) async {
    if (_started || !_live) return;
    _started = true;
    try {
      if (await _bootstrap() == null || !_live) return;
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      if (!_live) { await server.close(); return; }
      _server = server;
      final token = random(32);
      server.listen((s) {
        if (!_live || _sockets.length >= 3 || _wire != null) {
          s.destroy();
          return;
        }
        unawaited(_attach(s, token, null));
      }, onError: (Object _) => close());
      final id = await control.publish(server.port);
      if (id == null || !_id.hasMatch(id)) return close();
      if (!_live) { await control.remove(id); return; }
      _published = id;
      await announce(id, base64Encode(token));
    } catch (_) { close(); }
  }

  Future<void> dial(Object? id, Object? key) async {
    if (_started || !_live || id is! String || !_id.hasMatch(id)) return;
    final token = _token(key);
    if (token == null) return;
    try {
      _started = true;
      for (var i = 0; i < 12 && _live && _wire == null; i++) {
        // Tor can restart on a different SOCKS port during a handover.
        final port = await _bootstrap();
        if (port == null || !_live) return;
        try {
          final socket = await Socket.connect(InternetAddress.loopbackIPv4, port,
              timeout: const Duration(seconds: 2));
          await _attach(socket, token, id);
        } catch (_) {}
        if (_wire == null && _live && i < 11) {
          final delay = i == 0 ? (group ? 500 : 300) : i == 1 ? (group ? 1000 : 750) : 2000;
          await Future<void>.delayed(Duration(milliseconds: delay));
        }
      }
    } catch (_) { close(); }
  }

  Future<void> _attach(Socket socket, Uint8List token, String? id) async {
    if (!_live) { socket.destroy(); return; }
    _sockets.add(socket);
    final wire = _Wire(socket);
    try {
      unawaited(socket.done.catchError((Object _) {}));
      socket.setOption(SocketOption.tcpNoDelay, true);
      if (id != null) await wire.connect(id).timeout(const Duration(seconds: 14));
      await wire.authenticate(token, id == null).timeout(const Duration(seconds: 8));
      if (!_live || _wire != null) throw const FormatException();
      _wire = wire;
      unawaited(_server?.close());
      _server = null;
      opened();
      unawaited(_read(wire));
    } catch (_) {
      _sockets.remove(socket);
      socket.destroy();
    }
  }

  Future<void> _read(_Wire wire) async {
    try {
      while (_live) {
        final size = await wire.take(2);
        final length = size.first * 256 + size.last;
        if (!_size(length)) break;
        final data = await wire.take(length);
        if (!_live || !_valid(data)) break;
        packet(data);
      }
    } catch (_) {
      // The call manager handles loss without reusing the onion identity.
    } finally {
      if (!_closed) { close(); lost(); }
    }
  }

  // The visual socket is bidirectional. A receipt can arrive for an
  // authenticated remote frame while our own JPEG is flushing. Dropping
  // that receipt looks exactly like frame loss to the peer's video window.
  // Queue ONLY the small receipts, never media. Bound the queue by the
  // peer's three-frame window plus one; no queue survives channel closure.
  final _receipts = <({Uint8List bytes, Completer<bool> done})>[];
  final int receiptLimit;
  int _receiptQueued = 0, _receiptDropped = 0, _receiptFlushed = 0;
  Map<String, int> get receiptDiagnostics => {
    'torVideoReceiptsQueued': _receiptQueued,
    'torVideoReceiptsDropped': _receiptDropped,
    'torVideoReceiptsFlushed': _receiptFlushed,
  };

  void _dropReceipts() {
    for (final item in _receipts) {
      item.done.complete(false);
      _receiptDropped++;
    }
    _receipts.clear();
  }

  Future<void> _write(_Wire wire, Uint8List data) async {
    final bytes = Uint8List(2 + data.length);
    ByteData.sublistView(bytes).setUint16(0, data.length);
    bytes.setRange(2, bytes.length, data);
    wire.socket.add(bytes);
    await wire.socket.flush().timeout(const Duration(seconds: 2));
  }

  Future<bool> send(Uint8List data) async {
    final wire = _wire;
    if (wire == null || !_live || !_valid(data)) return false;
    if (_writing) {
      if (!video || !feedback || data.length != 17) return false;
      if (_receipts.length >= receiptLimit.clamp(4, 12)) {
        _receiptDropped++;
        return false;
      }
      _receiptQueued++;
      final done = Completer<bool>();
      _receipts.add((bytes: Uint8List.fromList(data), done: done));
      return done.future;
    }
    _writing = true;
    try {
      await _write(wire, data);
      final submitted = _live && identical(wire, _wire);
      // A receipt has priority over the next frame, but does not wait in
      // any cross-session queue or change the wire format.
      while (_receipts.isNotEmpty && _live && identical(wire, _wire)) {
        final item = _receipts.removeAt(0);
        try {
          await _write(wire, item.bytes);
          final delivered = _live && identical(wire, _wire);
          if (delivered) { _receiptFlushed++; } else { _receiptDropped++; }
          item.done.complete(delivered);
        } catch (_) {
          _receiptDropped++;
          item.done.complete(false);
          rethrow;
        }
      }
      return submitted && _live;
    } catch (_) {
      if (!_closed) { close(); lost(); }
      return false;
    } finally {
      _dropReceipts();
      _writing = false;
    }
  }

  void _retire() {
    final id = _published;
    _published = null;
    if (id != null) unawaited(control.remove(id).catchError((Object _) {}));
    unawaited(_server?.close());
    _server = null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _dropReceipts();
    _retire();
    for (final s in _sockets) { s.destroy(); }
    _sockets.clear();
  }
}
