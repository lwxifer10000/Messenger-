import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/delivery_plan.dart';

void main() {
  test('attachments follow text priority and never fall back to LoRa', () {
    for (var mask = 0; mask < 128; mask++) {
      bool bit(int n) => (mask & (1 << n)) != 0;
      final medium = bit(0) ? 'wifi-aware' : bit(1) ? 'ble' : null;
      final path = attachmentPath(
        wifiPeer: bit(2),
        mobilePeer: bit(3),
        relay: bit(4),
        directOnly: true,
        radioOnly: bit(5),
        restricted: bit(6),
        node: medium == null ? null : 'peer',
        medium: medium,
      );
      final expected = [
        if (!bit(5) && !bit(6)) ...[
          if (bit(2)) 'p2pWifi',
          if (bit(0)) 'peer',
          if (bit(3)) 'p2pMobile',
          if (bit(4)) 'mqttRelay',
          if (bit(1)) 'peer',
        ],
      ];
      expect(path?.via, expected.firstOrNull, reason: 'mask $mask');
    }
  });
}
