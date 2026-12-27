import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/direct_peer.dart';
import 'package:ripplo/util/byte_encoding.dart';

void main() {
  test('retired invitations cannot dial local interfaces or internet addresses', () async {
    expect(await DirectPeer.addresses(), [InternetAddress.loopbackIPv4]);
    for (final ip in ['192.168.1.1', '100.64.1.2', '203.0.113.1', '2001:db8::1', '::']) {
      expect(DirectPeer.suitable(InternetAddress(ip)), isFalse);
    }
  });
  test('private and carrier addresses are flagged for direct invitations', () {
    for (final ip in [
      '192.168.1.1',
      '10.0.0.1',
      '172.31.0.1',
      '100.64.0.1',
      '100.127.255.254',
      'fd00::1',
    ]) {
      expect(DirectPeer.privateAddress(InternetAddress(ip)), isTrue);
    }
    for (final ip in [
      '172.32.0.1',
      '100.128.0.1',
      '100.63.0.1',
      '2001:db8::1',
    ]) {
      expect(DirectPeer.privateAddress(InternetAddress(ip)), isFalse);
    }
  });
  test('all path combinations respect Wi-Fi, data, Bluetooth, radio order', () {
    for (var mask = 0; mask < 64; mask++) {
      bool has(int bit) => mask & bit != 0;
      expect(
        messagePaths(
          wifiPeer: has(1),
          mobilePeer: has(2),
          localWifi: has(4),
          bluetooth: has(32),
          radio: has(8),
          radioOnly: has(16),
        ),
        [
          if (!has(16)) ...[
            if (has(1)) 'p2pWifi',
            if (has(4)) 'localWifi',
            if (has(2)) 'p2pMobile',
            if (has(32)) 'bluetooth',
          ],
          if (has(8)) 'meshtastic',
        ],
      );
    }
  });
  test(
    'real TCP invitation, reject wrong key and reuse, bidirectional frames and revocation',
    () async {
      final ip = (await DirectPeer.addresses()).first;
      final key = random(32);
      bool allowed = true;
      final ready = Completer<void>();
      final received = Completer<Uint8List>();
      final reply = Completer<Uint8List>();
      DirectPeer endpoint(Completer<Uint8List> target) {
        late final DirectPeer p;
        p = DirectPeer(
          authorized: () => allowed,
          receive: (data) async => target.complete(data),
          changed: () {
            if (p.connected && target == received && !ready.isCompleted) {
              ready.complete();
            }
          },
        );
        addTearDown(p.close);
        return p;
      }

      final a = endpoint(received), b = endpoint(reply);
      final ticket = await a.invite(ip, key);
      expect(ticket, isNot(contains(ip.address)));
      await expectLater(
        endpoint(reply).join(ticket, random(32)),
        throwsA(anything),
      );
      await b.join(ticket, key);
      await ready.future.timeout(const Duration(seconds: 3));
      await expectLater(endpoint(reply).join(ticket, key), throwsA(anything));
      expect(await b.send(Uint8List.fromList([0, 2])), false);
      final packet = Uint8List.fromList([1, ...random(70000)]);
      expect(await b.send(packet), true);
      expect(await received.future, packet);
      expect(await a.send(Uint8List.fromList([1, 4])), true);
      expect(await reply.future, [1, 4]);
      allowed = false;
      expect(await a.send(packet), false);
    },
  );
}
