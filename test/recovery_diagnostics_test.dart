import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';

void main() {
  test('233 recovery statistics use bounded observations and no identifiers', () {
    final stats = RouteRecoveryDiagnostics();
    expect(stats.snapshot(), {'routeRecoverySamples': 0});
    stats.observe(-1);
    stats.observe(86400001);
    expect(stats.snapshot(), {'routeRecoverySamples': 0});
    for (final elapsed in [0, 100, 200, 300]) {
      stats.observe(elapsed);
    }
    expect(stats.snapshot(), {
      'routeRecoverySamples': 4,
      'routeRecoveryMeanMs': 150,
      'routeRecoveryMaxMs': 300,
    });
  });
  test('233 delay breakdown excludes unknown text, preserves counts', () {
    expect(
      diagnosticDelayBreakdown({
        'rtcOffline': 2,
        'receipt213': 1,
        'someone@example.org': 2,
        'private onion host': 3,
        'paused213': 0,
        'file213': -1,
      }),
      {'rtcOffline': 2, 'receipt213': 1, 'other': 5},
    );
  });
}
