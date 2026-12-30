import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'core_msgs_test.dart' hide main;
import 'simplex_test.dart' show MailboxGateway, Mailbox, pair, path, localPolicy;
import 'internet_routes_test.dart' show StableMesh;

class _BrokenDiscovery extends StableMesh {
  bool fail = false;
  @override
  Future<void> setHello(String card, bool hidden) async {
    if (fail) throw StateError('discovery unavailable');
    await super.setHello(card, hidden);
  }
}

void main() {
  setUp(nodes.clear);
  test('227 automatic updates wait for calls, readiness and opt-in', () async {
    final a = await user('Ana');
    addTearDown(a.core.close);
    a.state.settings.autoUpdate = true;
    expect(a.core.canAutoUpdate, isTrue);
    for (final status in ['ringing', 'connecting', 'active']) {
      a.state.call = {'id': 'test', 'status': status};
      expect(a.core.canAutoUpdate, isFalse);
    }
    a.state.call = null;
    expect(a.core.canAutoUpdate, isTrue);
    a.state.ready = false;
    expect(a.core.canAutoUpdate, isFalse);
    a.state.ready = true;
    a.state.settings.autoUpdate = false;
    expect(a.core.canAutoUpdate, isFalse);
  });
  test(
    'failed discovery shutdown blocks sending until the same profile is successfully reapplied',
    () async {
      final mesh = _BrokenDiscovery(), mailbox = Mailbox();
      final a = Core(
        mesh: mesh,
        raw: MemoryRawStore(),
        notifier: (_) {},
        mobileFactory: () async => mailbox,
        torGateway: MailboxGateway(),
      );
      await a.init();
      addTearDown(a.close);
      await a.createProfile('Test');
      await a.mobile.enable(localPolicy);
      mesh.fail = true;
      await expectLater(
        a.changeSecurityProfile(SecurityProfile.maximum),
        throwsStateError,
      );
      expect(a.profileIncomplete, true);
      expect(a.state.settings.maximum, true);
      expect(a.mobile.enabled, false);
      expect(mailbox.running, false);
      expect(a.state.settings.autoUpdate, false);
      mesh.fail = false;
      await a.changeSecurityProfile(SecurityProfile.maximum);
      expect(a.profileIncomplete, false);
      expect(a.mobile.enabled, true);
      await a.changeSecurityProfile(SecurityProfile.balanced);
      expect(a.mobile.enabled, true);
    },
  );
  test('profile survives restart and requires Tor on every profile', () async {
    final raw = MemoryRawStore(), mesh = StableMesh(), mailbox = Mailbox();
    Core create() => Core(
      mesh: mesh,
      raw: raw,
      notifier: (_) {},
      mobileFactory: () async => mailbox,
      torGateway: MailboxGateway(),
    );
    final a = create();
    await a.init();
    await a.createProfile('Ada');
    expect(a.state.settings.profile, SecurityProfile.balanced);
    a.state.call = {'id': 'test', 'status': 'active'};
    await expectLater(
      a.changeSecurityProfile(SecurityProfile.maximum),
      throwsA(anything),
    );
    expect(a.state.settings.profile, SecurityProfile.balanced);
    a.state.call = null;
    await a.mobile.enable(localPolicy);
    await a.saveSettings({
      'readReceipts': true,
      'privateAlerts': false,
      'autoVideoPreview': true,
    });
    await a.changeSecurityProfile(SecurityProfile.maximum);
    expect(a.mobile.pausedByProfile, false);
    expect(a.state.settings.torSmp, true);
    expect(mailbox.running, false);
    await a.close();
    final b = create();
    addTearDown(b.close);
    await b.init();
    final prefs = b.state.settings;
    expect(prefs.maximum, true);
    expect(prefs.readReceipts, false);
    expect(prefs.privateAlerts, true);
    expect(prefs.autoVideoPreview, false);
    expect(prefs.directMesh, true);
    expect(prefs.relayOnly, true);
    expect(prefs.hidden, true);
    expect(b.mobile.pausedByProfile, false);
    expect(b.state.settings.torSmp, true);
    await expectLater(b.saveSettings({'relayOnly': false}), throwsA(anything));
    expect(mailbox.running, false);
    await b.changeSecurityProfile(SecurityProfile.balanced);
    expect(b.mobile.enabled, true);
    expect(prefs.readReceipts, false);
    expect(prefs.relayOnly, false);
  });
  test(
    'Performance uses the local hop, Balanced resumes SMP without downgrading Maximum messages',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final gateway = MailboxGateway();
      final (a, b) = await pair(x, y, gateway: gateway);
      await a.core.changeSecurityProfile(SecurityProfile.performance);
      final peer = a.core.contactOf(b.id)!;
      peer.conflict = true;
      expect(a.core.canCall(peer), false);
      expect(() => a.core.recipientsOf(b.id), throwsA(anything));
      peer.conflict = false;
      final m = await a.core.sendText(b.id, 'direct');
      await waitFor(() => m.status == 'delivered');
      expect(m['deliveryRoute'], 'localWifi');
      await waitFor(() => !a.core.profileBusy);
      gateway.online = false;
      x.stopDelay = 80;
      final changing = a.core.changeSecurityProfile(SecurityProfile.maximum);
      expect(a.core.mobile.available(b.id), false);
      await expectLater(
        a.core.changeSecurityProfile(SecurityProfile.balanced),
        throwsA(anything),
      );
      await changing;
      path(a, 'mobile', 2);
      await pause(120);
      expect(x.running, false);
      expect(a.core.rtc.available(b.id), false);
      expect(a.core.canCall(peer), false);
      final private = await a.core.sendText(b.id, 'private');
      await pause(150);
      expect(private.status, isNot('delivered'));
      expect(b.state.msgs(a.id)!.where((m) => m.text == 'private'), isEmpty);
      expect(x.running, false);
      await waitFor(() => !a.core.profileBusy);
      a.mesh.offline = b.mesh.offline = true;
      a.mesh.emit('neighbor', {
        'node': b.mesh.node,
        'up': false,
        'medium': 'lan',
      });
      await waitFor(() => a.core.localMedium(b.id) == null);
      final queued = await a.core.sendText(b.id, 'wait for consent');
      await waitFor(() => !a.core.profileBusy);
      expect(x.running, false);
      expect(queued.status, isNot('delivered'));
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == 'wait for consent'),
        isEmpty,
      );
      gateway.online = true;
      await a.core.changeSecurityProfile(SecurityProfile.balanced);
      await waitFor(() => a.core.mobile.available(b.id));
      // Neither a manual retry nor the normal SMP worker may resend
      // protected rows on a direct connection after leaving Maximum.
      await a.core.retry(queued.id);
      final next = await a.core.sendText(b.id, 'online');
      expect(next['torRequired'], isNull);
      await waitFor(() => next.status == 'delivered');
      for (final held in [private, queued]) {
        expect(held['torRequired'], true);
        expect(held.waiting, true);
        expect(a.state.outbox.containsKey(held.id), true);
        expect(await b.core.db.hasMsg('${a.id}.${held.id}'), false);
      }
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == 'online'),
        hasLength(1),
      );
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == 'direct'),
        hasLength(1),
      );
    },
  );
}
