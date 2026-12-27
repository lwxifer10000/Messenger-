import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';

import 'internet_routes_test.dart' show StableMesh;
import 'simplex_test.dart' show Mailbox;

void main() {
  test('retired opt-ins cannot reopen alongside SMP after upgrade', () async {
    final raw = MemoryRawStore();
    final mesh = StableMesh();
    Core open() => Core(
      mesh: mesh,
      raw: raw,
      notifier: (_) {},
      legacyRouteAdapters: false,
      mobileFactory: () async => Mailbox(),
    );
    final old = open();
    await old.init();
    await old.createProfile('Ana');
    final key = 'smpFallback/${old.state.profile!.ripploId}';
    await old.db.put('kv', '$key/autoRoutesV1', {
      'nostr': true,
      'bramble': true,
    });
    await old.close();
    final current = open();
    addTearDown(current.close);
    await current.init();
    expect(current.mobile.automaticRoutes, isFalse);
    expect(current.mobile.enabled, isFalse);
    await expectLater(current.mobile.setAutomaticRoutes(true), throwsStateError);
    expect(current.mobile.automaticRoutes, isFalse);
  });
}
