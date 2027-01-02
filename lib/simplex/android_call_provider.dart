import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'overlay_call_negotiation.dart';
import 'overlay_media_link.dart';
import 'transport_policy.dart';

typedef _Native = Int32 Function(Uint64, Int32, Pointer<Uint8>, Int32, Int32);
typedef _Io = int Function(int, int, Pointer<Uint8>, int, int);
const _channel = MethodChannel('org.meshchat.messenger/private-call');

OverlayCallProvider? androidCallProvider() =>
    const bool.fromEnvironment('MESSENGER_PRIVATE_CALLS') && Platform.isAndroid
    ? _AndroidCalls() : null;

/// Local publication only. The handle can be claimed once, by the same
/// accepted call, and cannot bind until normal authenticated negotiation.
abstract interface class LocalCallWarmup {
  void Function()? warm(String call, String peer, bool Function() current);
}

/// Zero means a revoked Lokinet router still owns its directory. Only that
/// case may wait. A live call, malformed input or a revoked handle fails fast.
Future<bool> startLokinetRouter(int Function() start) async {
  for (var attempt = 0; attempt <= 30; attempt++) {
    final status = start();
    if (status != 0) { return status == 1; }
    if (attempt < 30) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  return false;
}

class _AndroidCalls implements PendingCallProvider, LocalCallWarmup {
  ({String call, String peer, _Session session, Future<bool> started,
      bool Function() current, Timer limit})? _warm;

  Future<bool> _prepare(_Session session) async {
    try {
      final dir = await _channel.invokeMethod<String>('prepare', session.transport.name)
          .timeout(const Duration(seconds: 1));
      if (dir != null && dir.startsWith('/') && await session.start(dir)) {
        return true;
      }
    } catch (_) {
      // Local startup failure leaves the existing Tor channel untouched.
    }
    session.revoke();
    return false;
  }

  @override
  void Function()? warm(String call, String peer, bool Function() current) {
    const route = PrivateTransport.lokinet;
    if (_warm != null || !current() || !ready(route)) { return null; }
    final session = _Session(route, _drivers[route]!);
    void cancel() {
      if (_warm?.session != session) { return; }
      _warm?.limit.cancel();
      _warm = null;
      session.revoke();
    }
    final started = _prepare(session);
    _warm = (call: call, peer: peer, session: session, started: started,
        current: current, limit: Timer.periodic(const Duration(seconds: 1), (timer) {
          if (timer.tick >= 30 || !current()) cancel();
        }));
    unawaited(started.then((ok) {
      if (!ok || !current()) { cancel(); }
    }));
    return cancel;
  }

  final _drivers = <PrivateTransport, _Io>{};

  @override
  bool ready(PrivateTransport transport) {
    final name = switch (transport) {
      PrivateTransport.veilid => 'libmessenger_veilid.so',
      PrivateTransport.lokinet => 'libmessenger_lokinet.so',
      _ => null,
    };
    if (name == null) { return false; }
    try {
      _drivers.putIfAbsent(transport, () => DynamicLibrary.open(name)
          .lookupFunction<_Native, _Io>('messenger_io'));
      return true;
    } catch (_) { return false; }
  }

  final _pending = <(String, String, String, PrivateTransport), _Session>{};

  @override
  void cancelPending(String callId, String peer, String generation) {
    for (final entry in _pending.entries.toList()) {
      final key = entry.key;
      if (key.$1 == callId && key.$2 == peer && key.$3 == generation) {
        _pending.remove(key)?.revoke();
      }
    }
  }

  @override
  Future<OverlayCallReservation?> reserve(PrivateTransport transport, {
    required String callId, required String peer, required String generation,
  }) async {
    if (callId.isEmpty || peer.isEmpty ||
        !OverlayCallNegotiation.validGeneration(generation) || !ready(transport)) {
      return null;
    }
    final key = (callId, peer, generation, transport);
    if (_pending.containsKey(key)) { return null; }
    final candidate = _warm;
    if (candidate != null && !candidate.current()) {
      candidate.limit.cancel();
      _warm = null;
      candidate.session.revoke();
    }
    final warm = transport == PrivateTransport.lokinet && candidate != null &&
        identical(candidate, _warm) && candidate.call == callId && candidate.peer == peer
        ? candidate : null;
    if (warm != null) {
      warm.limit.cancel();
      _warm = null;
    }
    final session = warm?.session ?? _Session(transport, _drivers[transport]!);
    _pending[key] = session;
    try {
      final started = await (warm?.started ?? _prepare(session));
      if (started && session.live) { return session; }
    } finally {
      if (identical(_pending[key], session)) { _pending.remove(key); }
    }
    session.revoke();
    return null;
  }
}

// Each handle is scoped to one authenticated negotiation. Only encrypted
// challenge and media datagrams reach this interface. No socket fallback.
class _Session implements ReturnPathReservation, OverlayMediaDatagrams, VideoAdmission {
  _Session(this.transport, this._io);
  final _Io _io;
  final _buffer = calloc<Uint8>(3072);
  final _events = StreamController<Uint8List>();
  final _id = _newId();
  static int _newId() {
    final random = Random.secure();
    return ((1 + random.nextInt(0x3fffffff)) << 32) | random.nextInt(1 << 32);
  }
  Timer? _timer;
  bool _closed = false, _started = false, _connecting = false;
  @override
  final PrivateTransport transport;
  @override
  late final OverlayCallEndpoint endpoint;
  @override
  bool get live => _started && !_closed;
  @override
  Stream<Uint8List> get packets => _events.stream;
  bool get _veilid => transport == PrivateTransport.veilid;

  int _op(int op, [List<int>? bytes, int port = 0]) {
    if (_closed || (bytes != null && bytes.length > 3072)) { return -1; }
    if (bytes != null) { _buffer.asTypedList(bytes.length).setAll(0, bytes); }
    return _io(_id, op, _buffer, bytes?.length ?? 3072, port);
  }

  Future<int> _wait(int op) async {
    final elapsed = Stopwatch()..start();
    final limit = op == 1 ? OverlayCallNegotiation.startupBudget(transport)
        : OverlayCallNegotiation.bindBudget(transport);
    while (live && elapsed.elapsed < limit) {
      final result = _op(op);
      if (result != 0) { return result; }
      final early = !_veilid && elapsed.elapsed < const Duration(seconds: 10);
      final delayMs = op != 1 ? 25 : (early ? 50 : 200);
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    return -1;
  }

  Future<bool> start(String dir) async {
    final path = utf8.encode(dir);
    int launch() {
      final result = _op(0, path);
      // Mark ownership before any await so cancellation always frees it.
      _started = result == 1;
      return result;
    }
    if (_veilid) {
      launch();
    } else if (!await startLokinetRouter(launch)) {
      return false;
    }
    final n = await _wait(1);
    if (!live || n <= 0 || n > 3072) { return false; }
    final data = _buffer.asTypedList(n);
    final local = OverlayCallEndpoint.parse({
      'route': transport.name,
      'endpoint': _veilid ? base64Url.encode(data).replaceAll('=', '') : ascii.decode(data),
      if (!_veilid) 'port': 24001,
    });
    if (local == null) { return false; }
    endpoint = local;
    return true;
  }

  @override
  Future<OverlayMediaDatagrams?> connect(OverlayCallEndpoint remote) =>
      _connect(remote, 2);

  @override
  Future<OverlayMediaDatagrams?> listenFirst(OverlayCallEndpoint remote) =>
      _connect(remote, _veilid ? 2 : 8);

  Future<OverlayMediaDatagrams?> _connect(OverlayCallEndpoint remote, int operation) async {
    if (!live || _connecting || remote.transport != transport ||
        remote.value == endpoint.value) { return null; }
    _connecting = true;
    final bytes = _veilid ? base64Url.decode(base64Url.normalize(remote.value))
        : ascii.encode(remote.value);
    if (_op(operation, bytes, remote.port ?? 0) != 1 || await _wait(6) != 1 || !live) {
      revoke();
      return null;
    }
    var idle = 0;
    void drain() {
      if (!live) { return; }
      var received = false;
      for (var i = 0; i < 16 && live; i++) {
        final n = _op(4);
        if (n == 0) { break; }
        if (n < 0 || n > 1200) { revoke(); break; }
        received = true;
        _events.add(Uint8List.fromList(_buffer.asTypedList(n)));
      }
      idle = received ? 0 : idle + 1;
      if (live) {
        _timer = Timer(Duration(milliseconds: idle < 10 ? 10 : 30), drain);
      }
    }
    _timer = Timer(Duration.zero, drain);
    return this;
  }

  @override
  int tryVideo(Uint8List datagram) =>
      live && _timer != null && datagram.isNotEmpty && datagram.length <= 1200
          ? _op(7, datagram) : -1;

  @override
  Future<bool> send(Uint8List datagram) async =>
      live && _timer != null && datagram.isNotEmpty && datagram.length <= 1200 &&
      _op(3, datagram) == 1;

  @override
  void revoke() {
    if (_closed) { return; }
    _timer?.cancel();
    if (_started) { _op(5); }
    _closed = true;
    calloc.free(_buffer);
    unawaited(_events.close());
  }
}
