import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/subscription_sampler.dart';

void main() {
  test('two urgent lanes are checked now without starving 98 others', () {
    final sampler = SubscriptionSampler();
    final lanes = List.generate(100, (i) => i);
    final seen = <int>{};
    for (var i = 0; i < 50; i++) {
      final sample = sampler.sample(lanes, (n) => n >= 98);
      expect(sample, containsAll([98, 99]));
      expect(sample.length, 4);
      seen.addAll(sample);
    }
    expect(seen.length, 100);
    expect(sampler.sample<int>([], (_) => true), isEmpty);
    expect(sampler.sample([7], (_) => true), {7});
  });
}
