import 'dart:async';
import 'dart:io';
import 'dart:convert';

/// Local fault injector. No connection to a public service.
class RelayFixture {
  final Map<WebSocket, String> _topics = {};
  late final HttpServer _http;
  bool drop = false;
  bool tamper = false;
  bool duplicate = false;
  int messages = 0;
  int? dropNumber;
  int? holdNumber;
  void Function()? release;
  bool leaked = false;

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((req) async {
      final s = await WebSocketTransformer.upgrade(
        req,
        protocolSelector: (_) => 'mqtt',
      );
      try {
        await for (final frame in s) {
          final p = frame as List<int>;
          var i = 1;
          while (p[i++] >= 128) {}
          switch (p[0]) {
            case 16:
              s.add([32, 2, 0, 0]);
            case 130:
              _topics[s] = ascii.decode(p.sublist(i + 4, p.length - 1));
              s.add([144, 3, p[i], p[i + 1], 0]);
            case 192:
              s.add([208, 0]);
            case 48:
              final end = i + 2 + p[i] * 256 + p[i + 1];
              final topic = ascii.decode(p.sublist(i + 2, end));
              final data = p.length - end > 61;
              if (data) {
                messages++;
                leaked |= latin1.decode(p).contains('synthetic');
                if (drop || messages == dropNumber) continue;
              }
              for (final entry in _topics.entries.toList()) {
                if (topic != entry.value ||
                    entry.key.readyState != WebSocket.open) {
                  continue;
                }
                if (data && tamper) {
                  final altered = p.toList();
                  altered.last ^= 1;
                  entry.key.add(altered);
                  continue;
                }
                if (data && messages == holdNumber) {
                  release = () => entry.key.add(p);
                  continue;
                }
                entry.key.add(p);
                if (data && duplicate) entry.key.add(p);
              }
          }
        }
      } finally {
        _topics.remove(s);
      }
    });
  }

  Future<WebSocket> connect() => WebSocket.connect(
    'ws://127.0.0.1:${_http.port}/mqtt',
    protocols: ['mqtt'],
  );

  Future<void> close() async {
    await _http.close(force: true);
    await Future.wait(_topics.keys.toList().map((s) => s.close()));
  }
}
