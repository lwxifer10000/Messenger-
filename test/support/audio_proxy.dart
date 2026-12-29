import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/onion_audio.dart';

class AudioProxy implements AudioOnionControl {
  AudioProxy({this.allowReset = false});
  final bool allowReset;

  bool _expectedReset(Object error) => allowReset && error is SocketException &&
      error.osError?.errorCode == 104;

  final id = 'a' * 56;
  late final ServerSocket proxy;
  int? port;
  int polls = 0, removed = 0;
  final sockets = <Socket>[];

  Future<void> start() async {
    proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    proxy.listen((s) {
      _watch(s);
      unawaited(_run(s).onError<SocketException>((error, trace) {
        s.destroy();
        if (!_expectedReset(error)) {
          Error.throwWithStackTrace(error, trace);
        }
      }));
    });
  }

  void _watch(Socket socket) {
    sockets.add(socket);
    // Socket.done reports write failures separately from the input stream.
    // Forward a reset to the opposite endpoint, even during SOCKS setup.
    unawaited(socket.done.then<void>((_) {}).onError<SocketException>((error, trace) {
      socket.destroy();
      if (!_expectedReset(error)) {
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
      target.listen(socket.add, onDone: socket.destroy, cancelOnError: true,
          onError: (Object error, StackTrace trace) {
        socket.destroy();
        if (!_expectedReset(error)) {
          Error.throwWithStackTrace(error, trace);
        }
      });
    }
    target?.destroy();
  }

  @override
  Future<int?> poll() async { polls++; return proxy.port; }
  @override
  Future<String?> publish(int value) async { port = value; return id; }
  @override
  Future<void> remove(String value) async { expect(value, id); removed++; }
  Future<void> close() async {
    for (final socket in sockets) { socket.destroy(); }
    await proxy.close();
  }
}
