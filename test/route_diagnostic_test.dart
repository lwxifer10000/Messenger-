import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/routing/delivery_speed.dart';
import 'package:ripplo/routing/route_diagnostic.dart';

void main() {
  RouteDiagnostic sample({
    bool enabled = true,
    bool online = true,
    bool tor = true,
    int checked = 1,
    int peers = 1,
  }) => RouteDiagnostic(
    profile: SecurityProfile.maximum,
    network: InternetPath.wifi,
    radioOnly: false,
    offline: !online,
    incomplete: false,
    torReady: tor,
    simplexTor: true,
    simplexReady: tor,
    peers: peers,
    queued: 2,
    bridge: 'secret.example:443',
    samples: {
      for (final p in DeliveryPath.values)
        p: (
          enabled: enabled,
          eligible: 1,
          checked: checked,
          failed: false,
          degraded: false,
          receiptMs: 80,
        ),
    },
  );
  test(
    'Policy and live evidence take precedence over a historical receipt',
    () {
      for (final p in DeliveryPath.values) {
        expect(
          sample(enabled: false, online: false).finding(p),
          RouteFinding.disabled,
        );
        expect(sample(online: false).finding(p), RouteFinding.offline);
        expect(sample(tor: false).finding(p), RouteFinding.tor);
        expect(sample(checked: 0).finding(p), RouteFinding.checking);
        expect(sample(peers: 2).finding(p), RouteFinding.partial);
        expect(sample().finding(p), RouteFinding.checked);
      }
    },
  );
  test('Diagnostic export only reports a recognised bridge kind', () {
    final report = sample().report();
    expect(report, contains('bridge=unknown'));
    expect(report, isNot(contains('secret')));
    expect(report, contains('queued=2'));
    for (final path in DeliveryPath.values) {
      expect(report, contains('${path.name}=checked'));
    }
  });
}
