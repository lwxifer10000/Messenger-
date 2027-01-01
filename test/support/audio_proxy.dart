import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/onion_audio.dart';

class AudioProxy implements AudioOnionControl {
  AudioProxy({this.allowReset = false});
  final bool allowReset;

  final _cut = <Socket>{};
  final _blackholed = <Socket>{};
  int blackholedPackets = 0;
  Socket? _held;
  bool _ending = false;

  bool _expectedReset(Socket socket, Object error) {
    if (error is! SocketException) return false;
    final code = error.osError?.errorCode;
    // Linux may report ECONNRESET on read or EPIPE on an in-flight write.
    // Only the two deliberately severed sockets (or explicit teardown)
    // may lose writes. A broken live audio tunnel must still fail the test.
    if (_cut.contains(socket) || _blackholed.contains(socket) || _ending) {
      return code == 104 || code == 32;
    }
    return allowReset && code == 104;
  }

  // Simulate loss of the complete private media route, not just video.
  // Mark both ends before closing so only deliberate resets are accepted.
  void cutAllMedia() {
    final active = sockets.where((socket) => !_cut.contains(socket)).toList();
    expect(active.length, greaterThanOrEqualTo(2));
    _cut.addAll(active);
    for (final socket in active) {
      socket.destroy();
    }
  }

  // Simulate a radio handover that leaves TCP open but silently discards
  // all media. Newly negotiated sockets remain usable, so the real call
  // watchdog, not the test, must retire the stale private connection.
  void blackholeAllMedia() {
    final active = sockets.where((socket) => !_cut.contains(socket)).toList();
    expect(active.length, greaterThanOrEqualTo(4));
    expect(_blackholed, isEmpty);
    _blackholed.addAll(active);
  }

  bool _drop(Socket socket) {
    if (!_blackholed.contains(socket)) return false;
    blackholedPackets++;
    return true;
  }

  void cutVideo() {
    expect(sockets.length, greaterThanOrEqualTo(4));
    expect(sockets.length.isEven, isTrue);
    final pair = sockets.reversed.take(2).toList();
    expect(pair.any(_cut.contains), isFalse);
    _cut.addAll(pair);
    for (final socket in pair) {
      socket.destroy();
    }
  }

  // The client-facing socket reaches the caller, the service-facing
  // socket reaches the recipient. Discard in-flight video in both
  // directions while withholding EOF on just the selected endpoint.
  void Function() splitVideo({required bool callerFirst}) {
    expect(_held, isNull);
    expect(sockets.length, greaterThanOrEqualTo(4));
    expect(sockets.length.isEven, isTrue);
    final caller = sockets[sockets.length - 2], host = sockets.last;
    expect(_cut.contains(caller) || _cut.contains(host), isFalse);
    final held = callerFirst ? host : caller;
    _held = held;
    _cut.addAll([caller, host]);
    (callerFirst ? caller : host).destroy();
    return () {
      expect(_held, same(held));
      _held = null;
      held.destroy();
    };
  }

  void expectHangup() => _ending = true;

  final id = 'a' * 56;
  late final ServerSocket proxy;
  int? port;
  int polls = 0, removed = 0, abortedAccepts = 0;
  final sockets = <Socket>[];

  Future<void> start() async {
    proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    proxy.listen((s) {
      _watch(s);
      unawaited(_run(s).onError<SocketException>((error, trace) {
        s.destroy();
        if (!_expectedReset(s, error)) {
          Error.throwWithStackTrace(error, trace);
        }
      }));
    }, onError: (Object error, StackTrace trace) {
      // Linux can report an aborted SYN/accept on the listening socket,
      // before a Socket exists. Permit only bounded resets during an
      // explicit fault or teardown; established sockets still use _watch.
      if (error is SocketException && error.osError?.errorCode == 104 &&
          (_ending || allowReset || _cut.isNotEmpty || _blackholed.isNotEmpty)) {
        expect(++abortedAccepts, lessThanOrEqualTo(4),
            reason: 'Too many aborted accepts in the fault simulator');
        return;
      }
      Error.throwWithStackTrace(error, trace);
    });
  }

  void _watch(Socket socket) {
    sockets.add(socket);
    // Socket.done reports write failures separately from the input stream.
    // Forward a reset to the opposite endpoint, even during SOCKS setup.
    unawaited(socket.done.then<void>((_) {}).onError<SocketException>((error, trace) {
      socket.destroy();
      if (!_expectedReset(socket, error)) {
        Error.throwWithStackTrace(error, trace);
      }
    }));
  }

  Future<void> _run(Socket socket) async {
    final bytes = <int>[];
    Socket? target;
    var hello = false;
    await for (final data in socket) {
      if (target != null) {
        if (identical(_held, socket) || _drop(socket)) continue;
        if (_cut.contains(target)) break;
        target.add(data);
        continue;
      }
      bytes.addAll(data);
      if (!hello && bytes.length >= 3) {
        expect(bytes.take(3), [5,1,0]);
        bytes.removeRange(0, 3);
        socket.add([5,0]);
        hello = true;
      }
      if (!hello || bytes.length < 69) continue;
      expect(bytes, [5,1,0,3,62,...ascii.encode('$id.onion'),1,187]);
      target = await Socket.connect(InternetAddress.loopbackIPv4, port!);
      _watch(target);
      socket.add([5,0,0,1,127,0,0,1,1,187]);
      // A discarded onion attempt may reset the upstream TCP stream.
      // Forward that disconnect to the client so its real retry logic runs.
      target.listen((data) {
        if (!_cut.contains(socket) && !_drop(socket)) socket.add(data);
      }, onDone: () {
        if (!identical(_held, socket)) socket.destroy();
      }, cancelOnError: true,
          onError: (Object error, StackTrace trace) {
        if (!identical(_held, socket)) socket.destroy();
        if (!_expectedReset(socket, error)) {
          Error.throwWithStackTrace(error, trace);
        }
      });
    }
    if (!identical(_held, target)) target?.destroy();
  }

  @override
  Future<int?> poll() async { polls++; return proxy.port; }
  @override
  Future<String?> publish(int value) async { port = value; return id; }
  @override
  Future<void> remove(String value) async { expect(value, id); removed++; }
  Future<void> close() async {
    _ending = true;
    for (final socket in sockets) { socket.destroy(); }
    await proxy.close();
  }
}
