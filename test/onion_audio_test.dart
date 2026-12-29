import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/onion_audio.dart';
import 'support/audio_proxy.dart';

class _RestartingProxy extends AudioProxy {
  int? stale;
  @override
  Future<int?> poll() async {
    final current = await super.poll();
    return polls == 2 ? stale : current;
  }
}

void main() {
  test('Onion refreshes the SOCKS port after a Tor restart', () async {
    final proxy = _RestartingProxy();
    await proxy.start();
    addTearDown(proxy.close);
    final old = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    proxy.stale = old.port;
    var attempts = 0;
    old.listen((s) { attempts++; s.destroy(); });
    addTearDown(old.close);
    final connected = Completer<void>();
    final host = OnionAudio(proxy, () => true, connected.complete, (_) {}, () {});
    final client = OnionAudio(proxy, () => true, () {}, (_) {}, () {});
    addTearDown(host.close);
    addTearDown(client.close);
    await host.host(client.dial).timeout(const Duration(seconds: 6));
    await connected.future.timeout(const Duration(seconds: 2));
    expect(attempts, 1);
    expect(proxy.polls, 3);
  });

  test('Onion group channel isolates group packets and enforces consent', () async {
    final proxy = AudioProxy();
    await proxy.start();
    addTearDown(proxy.close);
    var approved = true;
    final connected = Completer<void>();
    final got = Completer<Uint8List>();
    final host = OnionAudio(proxy, () => approved, connected.complete,
        got.complete, () {}, group: true);
    final client = OnionAudio(proxy, () => approved, () {}, (_) {}, () {}, group: true);
    addTearDown(host.close);
    addTearDown(client.close);
    await host.host(client.dial);
    await connected.future.timeout(const Duration(seconds: 4));
    final packet = Uint8List(50000)..first = 7..[1] = 1;
    expect(await client.send(Uint8List(80)..first = 1), false);
    expect(await client.send(Uint8List(61001)..first = 7..[1] = 1), false);
    expect(await client.send(packet), true);
    expect(await got.future, packet);
    approved = false;
    expect(await client.send(packet), false);
  });

  test('Onion refuses arbitrary domains and malformed secrets before bootstrap', () async {
    final proxy = AudioProxy();
    final audio = OnionAudio(proxy, () => true, () => fail('opened'),
        (_) => fail('packet'), () => fail('lost'));
    await audio.dial('127.0.0.1', base64Encode(Uint8List(32)));
    await audio.dial(proxy.id, 'bad');
    expect(proxy.polls, 0);
    audio.close();
  });

  test('unauthenticated loopback socket never activates audio', () async {
    final proxy = AudioProxy();
    await proxy.start();
    addTearDown(proxy.close);
    var opened = false;
    final host = OnionAudio(proxy, () => true, () => opened = true,
        (_) => fail('packet'), () => fail('lost'));
    await host.host((id, token) async {
      expect(id, proxy.id);
      expect(base64Decode(token), hasLength(32));
    });
    final invalid = await Socket.connect(InternetAddress.loopbackIPv4, proxy.port!);
    invalid.add(Uint8List(64));
    await invalid.drain<void>().timeout(const Duration(seconds: 4));
    invalid.destroy();
    expect(opened, isFalse);
    host.close();
    host.close();
    expect(proxy.removed, 1);
  });

  test('Onion accepts only audio and stops on revoked consent', () async {
    final proxy = AudioProxy();
    await proxy.start();
    addTearDown(proxy.close);
    var allowed = true;
    final connected = Completer<void>();
    final got = Completer<Uint8List>();
    final host = OnionAudio(proxy, () => allowed, () => connected.complete(),
        got.complete, () {});
    final client = OnionAudio(proxy, () => allowed, () {}, (_) {}, () {});
    try {
      await host.host(client.dial);
      await connected.future.timeout(const Duration(seconds: 4));
      final data = Uint8List(80)..first = 1;
      expect(await client.send(Uint8List(80)), isFalse);
      expect(await client.send(data), isTrue);
      expect(await got.future, data);
      allowed = false;
      expect(await client.send(data), isFalse);
    } finally {
      host.close();
      client.close();
    }
  });
}
