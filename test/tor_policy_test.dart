import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/simplex/tor.dart';
import 'internet_routes_test.dart' show StableMesh;
import 'core_msgs_test.dart'
    show User, nodes, user, unlock, waitFor, pause, timing;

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
  test(
    'Tor-only outbox survives an app restart, retries and a profile switch',
    () async {
      nodes.clear();
      final raw = MemoryRawStore(), mesh = StableMesh();
      Core make() => Core(
        mesh: mesh,
        raw: raw,
        timing: timing,
        notifier: (_) {},
        torGateway: _Unavailable(),
        legacyRouteAdapters: false,
      );
      final first = make();
      await first.init();
      await first.createProfile('Ada');
      final a = User(
        mesh,
        first,
        first.state.profile!.ripploId,
        first.myInviteLink(),
      );
      final b = await user('Ben');
      addTearDown(b.core.close);
      await first.addContactFromLink(b.link);
      await unlock(a, b);
      await waitFor(() => first.state.outbox.isEmpty);
      mesh.offline = true;
      final older = await first.sendText(b.id, 'queued before Maximum');
      await waitFor(() => older.waiting);
      await first.changeSecurityProfile(SecurityProfile.maximum);
      expect(older['torRequired'], true);
      final pinned = await first.sendText(b.id, 'never downgrade');
      await waitFor(() => pinned.waiting);
      expect(pinned['torRequired'], true);
      expect(first.xftp.available(b.id), false);
      await first.changeSecurityProfile(SecurityProfile.balanced);
      await first.close();
      final restored = make();
      addTearDown(restored.close);
      await restored.init();
      mesh.offline = false;
      restored.onNeighbor({
        'node': restored.nodeOf(b.id)!,
        'up': true,
        'medium': 'lan',
        'kbps': 100,
      });
      for (final m in [older, pinned]) {
        expect(restored.state.outbox[m.id]?['torRequired'], true);
        await restored.retry(m.id);
      }
      restored.resendFor(b.id);
      await pause(250);
      for (final m in [older, pinned]) {
        expect(await b.core.db.hasMsg('${a.id}.${m.id}'), false);
        expect(restored.state.outbox[m.id]?.waiting, true);
      }
      final fresh = await restored.sendText(b.id, 'ordinary traffic');
      expect(fresh['torRequired'], isNull);
      await waitFor(() => fresh.status == 'delivered');
    },
  );
  test('Tor maintenance respects backoff and route reset', () {
    expect(MobileFallback.torPollDelay(38000, 3000), 35000);
    expect(MobileFallback.torPollDelay(38000, 36001), 2000);
    expect(MobileFallback.torPollDelay(0, 36001), 2000);
    expect(MobileFallback.torPollDelay(0, 36001, starting: true), 1000);
    expect(MobileFallback.torPollDelay(38000, 3000, starting: true), 35000);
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
    'Maximum always requires Tor and never enables a disabled transport',
    () async {
      nodes.clear();
      final raw = MemoryRawStore(), mesh = StableMesh(), gate = _Unavailable();
      Core make() =>
          Core(mesh: mesh, raw: raw, torGateway: gate, notifier: (_) {});
      final a = make();
      await a.init();
      await a.createProfile('Test');
      await a.changeSecurityProfile(SecurityProfile.maximum);
      a.state.settings['torSmp'] = false;
      expect(a.state.settings.torSmp, true);
      await a.close();
      final b = make();
      addTearDown(b.close);
      await b.init();
      expect(b.state.settings.torSmp, true);
      expect(b.mobile.enabled, false);
      expect(gate.attempts, 0);
      await b.changeSecurityProfile(SecurityProfile.maximum);
      expect(b.state.settings.torSmp, true);
      expect(b.state.settings.maximum, true);
    },
  );
}
