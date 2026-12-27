import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/delivery_speed.dart';

void main() {
  test(
    'learn recipient latency, skip failures and isolate peers and networks',
    () {
      final speed = DeliverySpeed();
      const paths = DeliveryPath.values;
      for (final (path, delay) in [
        (DeliveryPath.simplex, 800),
        (DeliveryPath.nostr, 350),
        (DeliveryPath.briar, 80),
      ]) {
        expect(speed.rank('a', paths, 1000).first, path);
        speed.start('a', 'id', path, 1000);
        speed.confirmed('a', 'id', path, 1000 + delay);
      }
      expect(speed.rank('a', paths, 2000), [
        DeliveryPath.briar,
        DeliveryPath.nostr,
        DeliveryPath.simplex,
      ]);
      expect(speed.rank('b', paths, 2000).first, DeliveryPath.simplex);
      speed.start('a', 'fail', DeliveryPath.briar, 2100);
      speed.failed('a', 'fail', DeliveryPath.briar, 2300);
      expect(speed.rank('a', paths, 2400).first, DeliveryPath.nostr);
      expect(speed.rank('a', paths, 33000).first, DeliveryPath.briar);
      expect(speed.rank('a', [DeliveryPath.nostr], 33000), [
        DeliveryPath.nostr,
      ]);
      expect(
        speed.rank('a', paths, 33000, rejected: DeliveryPath.briar).last,
        DeliveryPath.briar,
      );
      speed.reset();
      expect(speed.rank('a', paths, 34000), paths);
      expect(speed.rank('a', [], 34000), isEmpty);
    },
  );
}
