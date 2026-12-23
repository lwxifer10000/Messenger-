import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/simplex/tor.dart';
import 'internet_routes_test.dart' show StableMesh;
import 'core_msgs_test.dart' show nodes;

class _Config implements SimplexTransport {
  Map config = {'tcpTimeoutPerKb': 5000};
  Map reported = {};
  @override
  Future<bool> drain() async => false;
  @override
  Future<Map> command(String cmd) async {
    if (cmd == '/network') {
      return {
        'result': {
          'type': 'networkConfig',
          'networkConfig': {...config, ...reported},
        },
      };
    }
    expect(cmd, startsWith('/_network '));
    config = jsonDecode(cmd.substring('/_network '.length)) as Map;
    return {
      'result': {'type': 'cmdOk'},
    };
  }
}

class _Unavailable implements TorGateway {
  int attempts = 0;
  @override
  Future<int?> poll() async {
    attempts++;
    return null;
  }

  @override
  Future<void> stop() async {}
}

void main() {
  test('Tor maintenance respects backoff and route reset', () {
    expect(MobileFallback.torPollDelay(38000, 3000), 35000);
    expect(MobileFallback.torPollDelay(38000, 36001), 2000);
    expect(MobileFallback.torPollDelay(0, 36001), 2000);
  });

  test(
    'SimpleX proxy readback requires the requested loopback endpoint and policy',
    () async {
      final api = _Config();
      final engine = SimplexChat(api);
      for (final port in [0, -1, 65536]) {
        await expectLater(engine.configureProxy(port), throwsStateError);
      }
      for (final entry in {
        'socksProxy': '127.0.0.1:9050',
        'socksMode': 'onion',
        'hostMode': 'public',
        'smpProxyMode': 'always',
        'smpProxyFallback': 'allow',
      }.entries) {
        api.reported = {entry.key: entry.value};
        await expectLater(engine.configureProxy(17771), throwsStateError);
      }
      api.reported = {};
      await engine.configureProxy(17771);
      expect(api.config['socksProxy'], '127.0.0.1:17771');
      expect(api.config['tcpTimeoutPerKb'], 5000);
      engine.running = true;
      await expectLater(engine.configureProxy(null), throwsStateError);
      engine.running = false;
      await engine.configureProxy(null);
      expect(api.config.containsKey('socksProxy'), false);
    },
  );
  test(
    'Maximum does not enroll a user in SimpleX or silently opt in to Tor on upgrade',
    () async {
      nodes.clear();
      final raw = MemoryRawStore(), mesh = StableMesh(), gate = _Unavailable();
      Core make() =>
          Core(mesh: mesh, raw: raw, torGateway: gate, notifier: (_) {});
      final a = make();
      await a.init();
      await a.createProfile('Test');
      await a.changeSecurityProfile(SecurityProfile.maximum);
      expect(a.state.settings.torSmp, false);
      await a.changeSecurityProfile(SecurityProfile.maximum, useTor: true);
      expect(a.state.settings.torSmp, true);
      await a.close();
      final b = make();
      addTearDown(b.close);
      await b.init();
      expect(b.state.settings.torSmp, true);
      expect(b.mobile.enabled, false);
      expect(gate.attempts, 0);
      await b.changeSecurityProfile(SecurityProfile.maximum);
      expect(b.state.settings.torSmp, false);
      expect(b.state.settings.maximum, true);
    },
  );
}
