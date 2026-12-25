import 'dart:async';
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
  test(
    'simultaneous startup publishes one listener and retries a missing address',
    () async {
      final link = OnionLink((_, _) async => null);
      addTearDown(link.close);
      final ports = <int>[];
      Future<String?> publish(int port) async {
        ports.add(port);
        return null;
      }

      await Future.wait([link.start(publish), link.start(publish)]);
      expect(ports, hasLength(1));
      expect(link.ready, isFalse);
      await link.start((port) async {
        ports.add(port);
        return 'a' * 56;
      });
      expect(ports[1], ports.first);
      expect(link.ready, isTrue);
    },
  );
  test('revocation while saving prevents a late onion response', () async {
    final entered = Completer<void>(), resume = Completer<void>();
    final link = OnionLink((_, _) async {
      entered.complete();
      await resume.future;
      return Uint8List.fromList([1]);
    });
    addTearDown(link.close);
    late int port;
    await link.start((p) async {
      port = p;
      return 'b' * 56;
    });
    final client = await Socket.connect(InternetAddress.loopbackIPv4, port);
    addTearDown(client.destroy);
    client.add([...link.offer('peer')!.substring(57).codeUnits, 0, 0, 0, 1, 1]);
    await client.flush();
    await entered.future;
    link.forget('peer');
    resume.complete();
    expect(await client.toList().timeout(const Duration(seconds: 3)), isEmpty);
  });

  test(
    'no Snowflake connections without separate consent across repeated timeouts',
    () async {
      final gate = _Gateway();
      final cycle = BridgeCycle();
      for (var i = 0; i < 60; i++) {
        await cycle.poll(gate, i * 100000, '');
      }
      expect(gate.stops, greaterThan(3));
      expect(gate.attempts, everyElement('obfs4'));
    },
  );
  test(
    'onion retries are bounded, isolated, and reset by a fresh offer',
    () async {
      int time = 0;
      final link = OnionLink((_, _) async => null, clock: () => time);
      addTearDown(link.close);
      String offer(String c) => '${c * 56}:${'a' * 64}';
      link.learn('A', offer('a'));
      link.learn('B', offer('b'));
      final pending = Completer<bool>();
      final first = link.attempt('A', () => pending.future);
      expect(link.hasRoute('A'), false);
      expect(link.hasRoute('B'), true);
      pending.complete(false);
      expect(await first, false);
      link.learn('A', offer('a'));
      expect(link.cooling, 1);
      expect(await link.attempt('A', () async => fail('too early')), false);
      time = 12001;
      expect(link.hasRoute('A'), true);
      expect(await link.attempt('A', () async => false), false);
      time += 15000;
      expect(link.hasRoute('A'), false);
      link.learn('A', offer('c'));
      expect(link.cooling, 0);
      final old = Completer<bool>();
      final previous = link.attempt('A', () => old.future);
      link.learn('A', offer('d'));
      old.complete(false);
      await previous;
      expect(await link.attempt('A', () async => true), true);
      expect(link.hasRoute('A'), true);
      link.forget('A');
      expect(link.hasRoute('A'), false);
    },
  );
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
        await cycle.poll(gate, time, web, snowflake: true);
      }
      expect(gate.attempts, ['webtunnel', 'obfs4', 'snowflake']);
      expect(gate.stops, 3);
      gate.port = 1234;
      for (var i = 0; i < 20; i++) {
        expect(
          await cycle.poll(gate, 306000 + i * 10000, web, snowflake: true),
          1234,
        );
        expect(cycle.active, 'webtunnel');
      }
      expect(gate.stops, 3);
    },
  );
  test('public bridges require no private bridge', () async {
    final gate = _Gateway();
    final cycle = BridgeCycle();
    for (final time in [0, 90000, 94000]) {
      await cycle.poll(gate, time, '', snowflake: true);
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
