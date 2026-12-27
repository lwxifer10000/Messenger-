import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/mqtt_relay.dart';

void main() {
  test('MQTT handles fragment boundaries and coalesced packets', () async {
    final packets = await mqttPackets(
      Stream.fromIterable([
        [32],
        [2, 0],
        [0, 208, 0, 48, 128],
        [1, ...List.filled(90, 1)],
        [...List.filled(38, 1), 144, 3, 0, 1, 0],
      ]),
    ).toList();
    expect(packets.map((p) => p.$1), [32, 208, 48, 144]);
    expect(packets[2].$2, Uint8List.fromList(List.filled(128, 1)));
    expect(packets[3].$2, [0, 1, 0]);
  });
  test(
    'MQTT rejects text, excessive declarations and oversize frames',
    () async {
      for (final data in [
        'text',
        [48, 255, 255, 127],
        [48, 128, 128, 128, 0],
        Uint8List(512 * 1024 + 1),
      ]) {
        await expectLater(
          mqttPackets(Stream.value(data)).drain<void>(),
          throwsFormatException,
        );
      }
    },
  );
  test('production dialer only accepts the authorized TLS endpoints', () async {
    for (final address in [
      'ws://broker.emqx.io:8084/mqtt',
      'wss://localhost/mqtt',
    ]) {
      await expectLater(publicRelay(address), throwsArgumentError);
    }
  });
}
