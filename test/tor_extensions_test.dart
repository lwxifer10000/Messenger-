import 'package:ripplo/simplex/onion.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'support/retired/onion_link.dart';
import 'package:ripplo/simplex/tor.dart';

class _Gateway implements TorExtensions {
  @override
  LegacyLink createLink(LegacyReceiver receive) => OnionLink(receive);

  int stops = 0;
  int? port;
  String? failure;
  final attempts = <String>[];
  @override
  Future<int?> poll() => throw StateError('direct not allowed');
  @override
  Future<String?> publish(int port) => throw StateError('not enabled');
  @override
  Future<int?> bridge(String kind, String line) async {
    attempts.add(kind);
    expect(line.isEmpty, kind != 'webtunnel');
    if (failure case final String code) throw PlatformException(code: code);
    return port;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

class _DirectGateway extends _Gateway {
  bool stalled = false;

  @override
  Future<int?> poll() async {
    if (stalled) throw Exception('control timeout');
    return port;
  }
}

class _ProgressGateway extends _Gateway implements TorProgress {
  int? progress;
  @override
  Future<int?> bootstrapProgress() async => progress;
}

class _DirectProgress extends _DirectGateway implements TorProgress {
  int value = 0;
  @override
  Future<int?> bootstrapProgress() async => value;
}

class _SlowProgress extends _DirectGateway implements TorProgress {
  final reading = Completer<void>();
  final result = Completer<int?>();

  @override
  Future<int?> bootstrapProgress() {
    reading.complete();
    return result.future;
  }
}

void main() {
  for (final bridge in [false, true]) {
    test(
      'late Tor status cannot stop the replacement circuit (bridge=$bridge)',
      () async {
        final gateway = _SlowProgress();
        final direct = TorBootstrap();
        final cycle = BridgeCycle();
        Future<int?> poll(int time, String network) => bridge
            ? cycle.poll(gateway, time, '', network: network)
            : direct.poll(gateway, time, network);
        expect(await poll(0, 'wifi'), isNull);
        final late = poll(180000, 'wifi');
        await gateway.reading.future;
        gateway.port = 9150;
        expect(await poll(180001, 'mobile'), 9150);
        gateway.result.complete(5);
        expect(await late, isNull);
        expect(gateway.stops, 0);
        expect(await poll(180002, 'mobile'), 9150);
        if (bridge) expect(cycle.active, 'obfs4');
      },
    );
  }

  test('invalidated bridge progress cannot extend a retired attempt', () async {
    final gateway = _SlowProgress();
    final cycle = BridgeCycle();
    await cycle.poll(gateway, 0, '');
    final old = cycle.poll(gateway, 90000, '');
    await gateway.reading.future;
    cycle.invalidatePending();
    gateway.result.complete(70);
    expect(await old, isNull);
    expect(gateway.stops, 0);
    final next = _ProgressGateway()..progress = 5;
    await cycle.poll(next, 90001, '');
    expect(next.stops, 1);
  });

  test('direct Tor gives advancing downloads two bounded extensions', () async {
    final gateway = _DirectProgress()..value = 30;
    final boot = TorBootstrap();
    for (final time in [0, 180000, 239999]) {
      expect(await boot.poll(gateway, time, 'wifi'), isNull);
    }
    gateway.value = 75;
    await boot.poll(gateway, 240000, 'mobile');
    expect(gateway.stops, 0);
    gateway.value = 90;
    await boot.poll(gateway, 300000, 'wifi');
    expect(gateway.stops, 1);
  });

  test(
    'direct Tor stops on stale progress or a failed control request',
    () async {
      for (final value in [5, 14, 35, 100]) {
        final gateway = _DirectProgress()..value = value;
        final boot = TorBootstrap();
        await boot.poll(gateway, 0, 'wifi');
        await boot.poll(gateway, 180000, 'wifi');
        if (value == 35) await boot.poll(gateway, 240000, 'wifi');
        expect(gateway.stops, 1);
      }
      final gateway = _DirectProgress()..value = 90;
      final boot = TorBootstrap();
      await boot.poll(gateway, 0, 'wifi');
      gateway.stalled = true;
      await boot.poll(gateway, 180000, 'wifi');
      expect(gateway.stops, 1);
    },
  );
  test('route flapping cannot starve the next bridge', () async {
    final gate = _ProgressGateway()..progress = 10;
    final cycle = BridgeCycle();
    for (final time in [0, 30000, 60000, 90000, 93000]) {
      await cycle.poll(
        gate,
        time,
        'test',
        network: time ~/ 30000 % 2 == 0 ? 'wifi' : 'cellular',
        snowflake: true,
      );
    }
    expect(gate.stops, 1);
    expect(gate.attempts.last, 'obfs4');
    gate.progress = 45;
    await cycle.poll(gate, 183000, 'test', network: 'wifi', snowflake: true);
    await cycle.poll(
      gate,
      273000,
      'test',
      network: 'cellular',
      snowflake: true,
    );
    await cycle.poll(
      gate,
      276000,
      'test',
      network: 'cellular',
      snowflake: true,
    );
    expect(gate.stops, 2);
    expect(gate.attempts.last, 'snowflake');
  });

  test(
    'failed bridge setup skips bootstrap but respects consent and backoff',
    () async {
      final gate = _ProgressGateway()
        ..failure = 'tor_config'
        ..progress = 80;
      final cycle = BridgeCycle();
      for (final t in [0, 2999, 3000, 6000, 35999]) {
        await cycle.poll(gate, t, 'test');
      }
      expect(gate.attempts, ['webtunnel', 'obfs4', 'meek_lite']);
      expect(gate.stops, 3);
      gate.failure = null;
      gate.port = 9150;
      expect(await cycle.poll(gate, 36000, 'test'), 9150);
      expect(cycle.active, 'webtunnel');
    },
  );

  test(
    'returning to Wi-Fi while connecting resumes its known bridge',
    () async {
      final gate = _Gateway()..port = 9150;
      final cycle = BridgeCycle();
      Future<int?> poll(int time, String network) =>
          cycle.poll(gate, time, '', network: network, snowflake: true);
      expect(await poll(0, 'wifi'), 9150);
      gate.port = null;
      await poll(1000, 'cellular');
      await poll(91000, 'cellular');
      await poll(94000, 'cellular');
      expect(gate.attempts.last, 'snowflake');
      await poll(95000, 'wifi');
      expect(gate.attempts.last, 'obfs4');
      expect(gate.stops, 2);
    },
  );

  test('transient control errors do not skip a bridge', () async {
    final gate = _Gateway()..failure = 'tor_control';
    final cycle = BridgeCycle();
    await expectLater(
      cycle.poll(gate, 0, ''),
      throwsA(isA<PlatformException>()),
    );
    expect(gate.stops, 0);
  });

  test(
    'slow bridges get bounded extra time only for directory progress',
    () async {
      for (final kind in ['obfs4', 'webtunnel', 'snowflake']) {
        final gate = _ProgressGateway();
        final cycle = BridgeCycle();
        Future<int?> poll(int time) => cycle.poll(
          gate,
          time,
          kind == 'webtunnel' ? 'test' : '',
          snowflake: true,
        );
        await poll(0);
        var start = 0;
        if (kind == 'snowflake') {
          gate.progress = 10;
          await poll(90000);
          start = 93000;
          await poll(start);
        }
        final stops = gate.stops;
        for (final entry in [45, 80, 95].asMap().entries) {
          expect(gate.attempts.last, kind);
          gate.progress = entry.value;
          expect(await poll(start + (entry.key + 1) * 90000), isNull);
          expect(gate.stops, stops + (entry.key == 2 ? 1 : 0));
        }
      }
    },
  );

  test(
    'failed bridge control at deadline ignores stale bootstrap progress',
    () async {
      final gate = _ProgressGateway()..progress = 80;
      final cycle = BridgeCycle();
      Future<int?> poll(int time) =>
          cycle.poll(gate, time, 'test', snowflake: true);
      for (final start in [0, 93000, 186000]) {
        gate.failure = null;
        await poll(start);
        gate.failure = 'tor_control';
        expect(await poll(start + 90000), isNull);
        await poll(start + 92999);
      }
      expect(gate.stops, 3);
      expect(gate.attempts, [
        'webtunnel',
        'webtunnel',
        'obfs4',
        'obfs4',
        'snowflake',
        'snowflake',
      ]);
    },
  );

  test('unchanged progress does not keep a stalled bridge alive', () async {
    final gate = _ProgressGateway()..progress = 45;
    final cycle = BridgeCycle();
    for (final time in [0, 90000, 180000]) {
      await cycle.poll(gate, time, '');
    }
    expect(gate.stops, 1);
  });

  test('direct Tor deadline survives repeated network changes', () async {
    final gate = _DirectGateway();
    final boot = TorBootstrap();
    for (final time in [0, 60000, 120000, 180000]) {
      await boot.poll(gate, time, time % 120000 == 0 ? 'wifi' : 'mobile');
    }
    expect(gate.stops, 1);
  });

  test('meek fallback needs neither Snowflake nor a custom bridge', () async {
    final gate = _Gateway()..failure = 'tor_config';
    final cycle = BridgeCycle();
    await cycle.poll(gate, 0, '');
    gate.failure = null;
    gate.port = 9150;
    expect(await cycle.poll(gate, 3000, ''), 9150);
    expect(gate.attempts, ['obfs4', 'meek_lite']);
    expect(cycle.active, 'meek_lite');
  });

  test('control timeout at the deadline does not block Tor recovery', () async {
    final gate = _DirectGateway();
    final boot = TorBootstrap();
    await boot.poll(gate, 0, 'wifi');
    gate.stalled = true;
    expect(await boot.poll(gate, 180000, 'wifi'), isNull);
    expect(gate.stops, 1);
    gate.stalled = false;
    gate.port = 9150;
    expect(await boot.poll(gate, 210000, 'wifi'), 9150);
  });

  test(
    'direct Tor recycles a stalled service and clears backoff on handover',
    () async {
      final gate = _DirectGateway();
      final boot = TorBootstrap();
      expect(await boot.poll(gate, 0, 'wifi'), isNull);
      expect(await boot.poll(gate, 179999, 'wifi'), isNull);
      expect(gate.stops, 0);
      expect(await boot.poll(gate, 180000, 'wifi'), isNull);
      expect(gate.stops, 1);
      gate.port = 9150;
      expect(await boot.poll(gate, 209999, 'wifi'), isNull);
      expect(await boot.poll(gate, 209999, 'mobile'), 9150);
      gate.port = null;
      await boot.poll(gate, 210000, 'mobile');
      gate.port = 9151;
      expect(await boot.poll(gate, 390000, 'mobile'), 9151);
      expect(gate.stops, 1);
    },
  );

  test('a bridge becoming ready at the deadline remains connected', () async {
    final gate = _Gateway();
    final cycle = BridgeCycle();
    await cycle.poll(gate, 0, '');
    gate.port = 9050;
    expect(await cycle.poll(gate, 90000, ''), 9050);
    expect(cycle.active, 'obfs4');
    expect(gate.stops, 0);
  });

  test('Onion SOCKS isolation follows contact, offer and network', () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    final link = OnionLink((_, _) async => null);
    addTearDown(link.close);
    final ids = <List<int>>[];
    proxy.listen((socket) async {
      socket.done.ignore();
      final bytes = <int>[];
      socket.add([5, 2]);
      try {
        await for (final chunk in socket) {
          bytes.addAll(chunk);
          if (bytes.length >= 23) {
            expect(bytes.take(5), [5, 1, 2, 1, 16]);
            expect(bytes.skip(21), [1, 65]);
            ids.add(bytes.sublist(5, 21));
            socket.add([1, 1]);
            await socket.flush();
            break;
          }
        }
      } finally {
        socket.destroy();
      }
    });
    Future<void> send(String peer, String token) async {
      link.learn(peer, "${'a' * 56}:${token * 64}");
      expect(await link.exchange(peer, proxy.port, Uint8List(1)), isNull);
    }

    await send('one', 'a');
    await send('one', 'a');
    await send('two', 'a');
    link.networkChanged();
    await send('one', 'a');
    await send('one', 'b');
    expect(ids, hasLength(5));
    expect(ids.first, ids[1]);
    expect(ids.map(base64Encode).toSet(), hasLength(4));
  });

  test('SOCKS disconnect during write leaves the packet unconfirmed', () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    proxy.listen((socket) async {
      socket.done.ignore();
      socket.add([5, 2, 1, 0, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
      try {
        await socket.flush();
      } on SocketException {
        // Peer may already have disconnected.
      } finally {
        socket.destroy();
      }
    });
    final link = OnionLink((_, _) async => null);
    addTearDown(link.close);
    link.learn('peer', "${'a' * 56}:${'b' * 64}");
    final confirmed = await link.attempt(
      'peer',
      () async =>
          await link.exchange('peer', proxy.port, Uint8List(65536)) != null,
    );
    expect(confirmed, isFalse);
    expect(link.cooling, 1);
  });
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
  test(
    'onion handover drops stale ACKs and isolates persistence errors',
    () async {
      final entered = Completer<void>(), resume = Completer<void>();
      final link = OnionLink((_, data) async {
        if (data.single == 1) {
          entered.complete();
          await resume.future;
        }
        if (data.single == 2) throw StateError('save failed');
        return Uint8List.fromList([data.single]);
      });
      addTearDown(link.close);
      late int port;
      await link.start((p) async {
        port = p;
        return 'b' * 56;
      });
      final token = link.offer('peer')!.substring(57);
      Future<List<int>> send(int value) async {
        final client = await Socket.connect(InternetAddress.loopbackIPv4, port);
        addTearDown(client.destroy);
        client.add([...token.codeUnits, 0, 0, 0, 1, value]);
        await client.flush();
        final bytes = await client.toList().timeout(const Duration(seconds: 3));
        return bytes.expand((b) => b).toList();
      }

      final first = send(1);
      await entered.future;
      link.networkChanged();
      expect(await first, isEmpty);
      resume.complete();
      expect(await send(2), isEmpty);
      expect(await send(3), [0, 0, 0, 1, 3]);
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
      expect(gate.attempts.toSet(), {'obfs4', 'meek_lite'});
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
  test(
    'handover releases pending onion exchange and ignores its stale success',
    () async {
      final link = OnionLink((_, _) async => null);
      addTearDown(link.close);
      link.learn('A', '${'a' * 56}:${'b' * 64}');
      final pending = Completer<bool>();
      final first = link.attempt('A', () => pending.future);
      link.networkChanged();
      expect(await link.attempt('A', () async => true), isTrue);
      pending.complete(true);
      expect(await first, isFalse);
      expect(link.cooling, 0);
    },
  );
  final web =
      'webtunnel [2001:db8::1]:443 ${'A' * 40} url=https://example.org/path ver=0.0.1';
  test('WebTunnel accepts one HTTPS bridge line only', () {
    expect(validWebTunnel(web), isTrue);
    final reversed = web.replaceFirst(
      'url=https://example.org/path ver=0.0.1',
      'ver=0.0.1 url=https://example.org/path',
    );
    expect(canonicalWebTunnel('Bridge\t$reversed'), web);
    expect(validWebTunnel(reversed), isTrue);
    expect(validWebTunnel('$reversed ver=0.0.2'), isFalse);
    expect(validWebTunnel('$reversed\nUseBridges 0'), isFalse);
    expect(canonicalWebTunnel('Bridge  $web'), web);
    expect(validWebTunnel('Bridge $web'), isTrue);
    expect(
      validWebTunnel(web.replaceFirst('[2001:db8::1]', '192.0.2.1')),
      isTrue,
    );
    for (final line in [
      web.replaceFirst('https', 'http'),
      web.replaceFirst('443', '65536'),
      web.replaceFirst('[2001:db8::1]', '999.999.999.999'),
      web.replaceFirst('example.org', 'example.org:0'),
      web.replaceFirst('example.org', 'example..org'),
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
        279000,
        369000,
        398999,
      ]) {
        await cycle.poll(gate, time, web, snowflake: true);
      }
      expect(gate.attempts, [
        'webtunnel',
        'webtunnel',
        'obfs4',
        'obfs4',
        'snowflake',
        'snowflake',
        'meek_lite',
        'meek_lite',
      ]);
      expect(gate.stops, 4);
      gate.port = 1234;
      for (var i = 0; i < 20; i++) {
        expect(
          await cycle.poll(gate, 399000 + i * 10000, web, snowflake: true),
          1234,
        );
        expect(cycle.active, 'webtunnel');
      }
      expect(gate.stops, 4);
    },
  );
  test('handover tries each enabled transport once before cooldown', () async {
    final gate = _Gateway()..failure = 'tor_config';
    final cycle = BridgeCycle();
    Future<int?> poll(int time, String network) =>
        cycle.poll(gate, time, web, network: network, snowflake: true);
    await poll(0, 'wifi');
    gate.failure = null;
    gate.port = 9150;
    await poll(3000, 'wifi');
    expect(cycle.active, 'obfs4');
    gate.failure = 'tor_config';
    await poll(4000, 'cellular');
    gate.failure = null;
    await poll(7000, 'cellular');
    expect(cycle.active, 'snowflake');
    gate.attempts.clear();
    gate.failure = 'tor_config';
    for (final t in [8000, 11000, 14000, 17000, 46999]) {
      await poll(t, 'wifi');
    }
    expect(gate.attempts, ['snowflake', 'obfs4', 'meek_lite', 'webtunnel']);
  });

  test('public bridges require no private bridge', () async {
    final gate = _Gateway();
    final cycle = BridgeCycle();
    for (final time in [0, 90000, 94000]) {
      await cycle.poll(gate, time, '', snowflake: true);
    }
    expect(gate.attempts, ['obfs4', 'obfs4', 'snowflake']);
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
