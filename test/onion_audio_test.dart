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
  test('238 two-way visual traffic preserves bounded receipts during writes', () async {
    final proxy = AudioProxy(allowReset: true);
    await proxy.start();
    addTearDown(proxy.close);
    final connected = Completer<void>();
    final atHost = <Uint8List>[], atClient = <Uint8List>[];
    final host = OnionAudio(proxy, () => true, connected.complete,
        atHost.add, () {}, video: true, feedback: true);
    final client = OnionAudio(proxy, () => true, () {},
        atClient.add, () {}, video: true, feedback: true);
    addTearDown(host.close);
    addTearDown(client.close);
    await host.host(client.dial);
    await connected.future.timeout(const Duration(seconds: 4));
    Uint8List media(int i) => Uint8List(50000)..first = 4..[1] = 1..last = i;
    Uint8List ack(int i) => Uint8List(17)..first = 5..last = i;
    final a = host.send(media(1));
    final b = client.send(media(2));
    // Both endpoints are still in the asynchronous write. Only receipts
    // are admitted; media never queues behind the busy socket.
    final receipts = [
      for (var i = 1; i <= 4; i++) host.send(ack(i)),
      for (var i = 5; i <= 8; i++) client.send(ack(i)),
    ];
    final refusedMedia = host.send(media(9));
    final refusedReceipt = client.send(ack(9));
    expect(await refusedMedia, isFalse);
    expect(await refusedReceipt, isFalse);
    expect(await Future.wait([a, b, ...receipts]), everyElement(isTrue));
    final deadline = Stopwatch()..start();
    while ((atHost.length < 5 || atClient.length < 5) && deadline.elapsedMilliseconds < 3000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(atHost.map((v) => v.last), [2, 5, 6, 7, 8]);
    expect(atClient.map((v) => v.last), [1, 1, 2, 3, 4]);
    expect(client.receiptDiagnostics['torVideoReceiptsQueued'], 4);
    expect(client.receiptDiagnostics['torVideoReceiptsDropped'], 1);
    expect(client.receiptDiagnostics['torVideoReceiptsFlushed'], 4);
    proxy.expectHangup();
  });

  test('238 closing a visual channel drops queued receipts without reusing them', () async {
    final proxy = AudioProxy(allowReset: true);
    await proxy.start();
    addTearDown(proxy.close);
    final connected = Completer<void>();
    final host = OnionAudio(proxy, () => true, connected.complete, (_) {}, () {},
        video: true, feedback: true);
    final client = OnionAudio(proxy, () => true, () {}, (_) {}, () {},
        video: true, feedback: true);
    addTearDown(host.close);
    addTearDown(client.close);
    await host.host(client.dial);
    await connected.future.timeout(const Duration(seconds: 4));
    final sending = client.send(Uint8List(50000)..first = 4..[1] = 1);
    final pending = client.send(Uint8List(17)..first = 5);
    proxy.expectHangup();
    client.close();
    expect(await pending.timeout(const Duration(seconds: 2)), isFalse);
    expect(await sending.timeout(const Duration(seconds: 3)), isFalse);
    expect(client.receiptDiagnostics['torVideoReceiptsDropped'], 1);
    expect(await client.send(Uint8List(17)..first = 5), isFalse);
  });

}
