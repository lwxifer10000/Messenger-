import 'package:ripplo/simplex/onion.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// One ephemeral Tor service. No contact IDs or message text in the preamble.
/// Tokens only select a contact. The core must still authenticate each packet.
class OnionLink implements LegacyLink {
  OnionLink(this.receive, {int Function()? clock}) : _clock = clock ?? _elapsed;
  static final _watch = Stopwatch()..start();
  static int _elapsed() => _watch.elapsedMilliseconds;
  final int Function() _clock;
  final _retry = <String, ({int failures, int until})>{};
  final _busy = <String, Object>{};
  @override
  int get peerCount => _remote.length;
  @override
  int get cooling => _retry.values.where((r) => r.until > _clock()).length;
  final Future<Uint8List?> Function(String, Uint8List) receive;
  final _local = <String, String>{};
  // Random SOCKS isolation credentials per contact and network. Reuse the
  // circuit for successive packets without sharing identifiers with Tor.
  final _isolation = <String, List<int>>{};
  final _remote = <String, String>{};
  final _connections = <Socket>{};
  final _outgoing = <Socket, String>{};
  final _incoming = <Socket, String>{};
  void _cancelPeer(String peer) {
    for (final socket
        in _outgoing.keys.where((s) => _outgoing[s] == peer).toList()) {
      socket.destroy();
    }
  }

  final _random = Random.secure();
  ServerSocket? _server;
  String? _address;
  int _network = 0;
  @override
  bool get closed => _closed;

  // A socket belongs to the old SOCKS circuit. Preserve the authenticated
  // offers and cooldowns, but never let a late failure penalize a new attempt.
  @override
  void networkChanged() {
    _network++;
    _isolation.clear();
    _incoming.clear();
    _outgoing.clear();
    _busy.clear();
    for (final socket in _connections.toList()) {
      _connections.remove(socket);
      socket.destroy();
    }
  }

  @override
  bool get ready => !_closed && _address != null;
  bool _closed = false;
  static const _limit = 65536;
  static final _offer = RegExp(r'^[a-z2-7]{56}:[a-f0-9]{64}$');

  Future<void>? _publishing;
  @override
  Future<void> start(Future<String?> Function(int) publish) =>
      _publishing ??= _start(publish).whenComplete(() {
        _publishing = null;
      });

  Future<void> _start(Future<String?> Function(int) publish) async {
    if (_closed || _address != null) return;
    if (_server == null) {
      final listener = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        shared: false,
      );
      if (_closed) {
        await listener.close();
        return;
      }
      _server = listener;
      listener.listen(
        _accept,
        onError: (Object error) {
          close();
        },
      );
    }
    final address = await publish(_server!.port);
    if (!_closed &&
        address != null &&
        RegExp(r'^[a-z2-7]{56}$').hasMatch(address)) {
      _address = address;
    }
  }

  @override
  String? offer(String peer) {
    if (_address == null || _closed) return null;
    final token = _local.putIfAbsent(
      peer,
      () => List.generate(
        32,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
    );
    return '$_address:$token';
  }

  @override
  void learn(String peer, Object? value) {
    if (!_closed &&
        value is String &&
        value.length == 121 &&
        _offer.hasMatch(value)) {
      if (_remote[peer] != value) {
        _cancelPeer(peer);
        _retry.remove(peer);
        _busy.remove(peer);
        _isolation.remove(peer);
        _remote[peer] = value;
      }
    }
  }

  @override
  bool hasRoute(String peer) =>
      !_closed &&
      _remote.containsKey(peer) &&
      !_busy.containsKey(peer) &&
      (_retry[peer]?.until ?? 0) <= _clock();

  // A socket write is insufficient. Only an authenticated saved receipt
  // resets the penalty for this exact offer.
  @override
  Future<bool> attempt(String peer, Future<bool> Function() deliver) async {
    if (!hasRoute(peer)) return false;
    final token = Object();
    _busy[peer] = token;
    var confirmed = false;
    try {
      confirmed = await deliver() && identical(_busy[peer], token);
      return confirmed;
    } finally {
      if (identical(_busy[peer], token)) {
        _busy.remove(peer);
        if (confirmed) {
          _retry.remove(peer);
        } else {
          final n = min(5, (_retry[peer]?.failures ?? 0) + 1);
          _retry[peer] = (
            failures: n,
            until: _clock() + (10000 << (n - 1)) + _random.nextInt(2001),
          );
        }
      }
    }
  }

  @override
  void forget(String peer) {
    _cancelPeer(peer);
    for (final socket
        in _incoming.keys.where((s) => _incoming[s] == peer).toList()) {
      _connections.remove(socket);
      _incoming.remove(socket);
      socket.destroy();
    }
    _busy.remove(peer);
    _retry.remove(peer);
    _isolation.remove(peer);
    _remote.remove(peer);
    _local.remove(peer);
  }

  @override
  void close() {
    _closed = true;
    _server?.close();
    _local.clear();
    _busy.clear();
    _retry.clear();
    _isolation.clear();
    _remote.clear();
    for (final socket in _connections) {
      socket.destroy();
    }
    _connections.clear();
    _incoming.clear();
    _outgoing.clear();
  }

  @override
  Future<Uint8List?> exchange(String peer, int port, Uint8List packet) async {
    final network = _network;
    final dest = _remote[peer];
    if (_closed ||
        dest == null ||
        packet.isEmpty ||
        packet.length > _limit ||
        _connections.length >= 6) {
      return null;
    }
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 2),
    );
    if (_closed ||
        network != _network ||
        _connections.length >= 6 ||
        _remote[peer] != dest) {
      socket.destroy();
      return null;
    }
    _outgoing[socket] = peer;
    return _run(socket, (reader) async {
      socket.add([5, 1, 2]);
      final hello = await reader.take(2);
      if (hello[0] != 5 || hello[1] != 2) {
        throw const FormatException('SOCKS negotiation');
      }
      if (_closed || network != _network || _remote[peer] != dest) return null;
      final isolation = _isolation.putIfAbsent(
        peer,
        () => List.generate(16, (_) => _random.nextInt(256)),
      );
      socket.add([1, isolation.length, ...isolation, 1, 65]);
      final auth = await reader.take(2);
      if (auth[0] != 1 || auth[1] != 0) {
        throw const FormatException('SOCKS isolation');
      }
      if (_closed || network != _network || _remote[peer] != dest) return null;
      final host = ascii.encode('${dest.substring(0, 56)}.onion');
      socket.add([5, 1, 0, 3, host.length, ...host, 1, 187]);
      final reply = await reader.take(4);
      if (reply[0] != 5 || reply[1] != 0 || reply[2] != 0) {
        throw const FormatException('SOCKS refused');
      }
      final size = switch (reply[3]) {
        1 => 4,
        4 => 16,
        3 => (await reader.take(1)).first,
        _ => throw const FormatException('SOCKS address'),
      };
      await reader.take(size + 2);
      if (_closed || network != _network || _remote[peer] != dest) return null;
      socket.add(ascii.encode(dest.substring(57)));
      _write(socket, packet);
      final response = await reader.packet();
      return !_closed && network == _network && _remote[peer] == dest
          ? response
          : null;
    });
  }

  Future<void> _accept(Socket socket) async {
    if (_closed || _connections.length >= 6) {
      socket.destroy();
      return;
    }
    final generation = _network;
    bool active() =>
        !_closed && generation == _network && _connections.contains(socket);
    await _run(socket, (reader) async {
      final token = ascii.decode(await reader.take(64));
      final peer = _local.entries
          .where((e) => e.value == token)
          .firstOrNull
          ?.key;
      if (peer == null || !active()) return null;
      _incoming[socket] = peer;
      final data = await reader.packet();
      if (!active() || _local[peer] != token) return null;
      final reply = await receive(peer, data);
      if (active() &&
          _local[peer] == token &&
          reply != null &&
          reply.isNotEmpty &&
          reply.length <= _limit) {
        _write(socket, reply);
        await socket.flush();
      }
      return null;
    });
  }

  static void _write(Socket socket, Uint8List bytes) {
    socket.add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
    socket.add(bytes);
  }

  Future<Uint8List?> _run(
    Socket socket,
    Future<Uint8List?> Function(_Reader) task,
  ) async {
    // IOSink reports asynchronous write failures separately from reads.
    // Only the protocol reply can confirm delivery, even on a clean close.
    socket.done.ignore();
    _connections.add(socket);
    final reader = _Reader(socket);
    try {
      return await task(reader).timeout(const Duration(seconds: 12));
    } on Exception {
      return null;
    } on StateError {
      // A revoked route may close its socket while a read is pending.
      // A failed persistence callback also leaves the packet unacknowledged.
      return null;
    } finally {
      _incoming.remove(socket);
      _outgoing.remove(socket);
      _connections.remove(socket);
      socket.destroy();
      await reader.stream.cancel();
    }
  }
}

class _Reader {
  _Reader(Socket socket) : stream = StreamIterator(socket);
  final StreamIterator<Uint8List> stream;
  Uint8List rest = Uint8List(0);
  Future<Uint8List> take(int count) async {
    final bytes = Uint8List(count);
    var offset = 0;
    while (offset < count) {
      if (rest.isEmpty) {
        if (!await stream.moveNext()) throw const FormatException('truncated');
        rest = stream.current;
      }
      final n = min(rest.length, count - offset);
      bytes.setRange(offset, offset + n, rest);
      rest = Uint8List.sublistView(rest, n);
      offset += n;
    }
    return bytes;
  }

  Future<Uint8List> packet() async {
    final size = ByteData.sublistView(await take(4)).getUint32(0);
    if (size < 1 || size > OnionLink._limit) {
      throw const FormatException('packet size');
    }
    return take(size);
  }
}
