import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/simplex/onion.dart';
import 'package:ripplo/simplex/tor.dart';

class _Gateway implements TorExtensions {
  int stops = 0;
  int? port;
  final attempts = <String>[];
  @override
  Future<int?> poll() => throw StateError('direct not allowed');
  @override
  Future<String?> publish(int port) => throw StateError('not enabled');
  @override
  Future<int?> bridge(String kind, String line) async {
    attempts.add(kind);
    expect(line.isEmpty, kind != 'webtunnel');
    return port;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  final web =
      'webtunnel [2001:db8::1]:443 ${'A' * 40} url=https://example.org/path ver=0.0.1';
  test('WebTunnel accepts one HTTPS bridge line only', () {
    expect(validWebTunnel(web), isTrue);
    for (final line in [
      web.replaceFirst('https', 'http'),
      '$web\nUseBridges 0',
      web.replaceFirst('path', 'path#bad'),
      'obfs4',
      web * 15,
    ]) {
      expect(validWebTunnel(line), isFalse);
    }
  });
  test(
    'automatic rotation never starts direct Tor, observes cooldown and keeps a working bridge',
    () async {
      final gate = _Gateway();
      final cycle = BridgeCycle();
      for (final time in [
        0,
        90000,
        92000,
        93000,
        183000,
        186000,
        276000,
        305999,
      ]) {
        await cycle.poll(gate, time, web);
      }
      expect(gate.attempts, ['webtunnel', 'obfs4', 'snowflake']);
      expect(gate.stops, 3);
      gate.port = 1234;
      for (var i = 0; i < 20; i++) {
        expect(await cycle.poll(gate, 306000 + i * 10000, web), 1234);
        expect(cycle.active, 'webtunnel');
      }
      expect(gate.stops, 3);
    },
  );
  test('public bridges require no private bridge', () async {
    final gate = _Gateway();
    final cycle = BridgeCycle();
    for (final time in [0, 90000, 94000]) {
      await cycle.poll(gate, time, '');
    }
    expect(gate.attempts, ['obfs4', 'snowflake']);
  });
  test(
    'malformed, revoked and oversized onion traffic never reaches Signal',
    () async {
      var calls = 0;
      final link = OnionLink((_, _) async {
        calls++;
        return null;
      });
      addTearDown(link.close);
      late int port;
      await link.start((p) async {
        port = p;
        return 'a' * 56;
      });
      final offer = link.offer('peer')!;
      expect(link.offer('other'), isNot(offer));
      for (final bad in [
        '127.0.0.1',
        '${offer}x',
        offer.replaceFirst('a', '1'),
      ]) {
        link.learn('peer', bad);
        expect(link.hasRoute('peer'), isFalse);
      }
      final token = offer.substring(57);
      Future<void> send(int length) async {
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
        socket.add([
          ...token.codeUnits,
          ...(ByteData(4)..setUint32(0, length)).buffer.asUint8List(),
          1,
        ]);
        await socket.flush();
        await socket.drain<void>().timeout(const Duration(seconds: 3));
        socket.destroy();
      }

      await send(65537);
      link.forget('peer');
      await send(1);
      expect(calls, 0);
      link.close();
      expect(link.offer('peer'), isNull);
    },
  );
}
