import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/diagnostic_log.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'delivery_audit_test.dart' show Stable;
import 'core_msgs_test.dart' as fixture;

void main() {
  test(
    'reorganized preferences survive closing and reopening the core',
    () async {
      final reader = Core(
        mesh: Stable(),
        raw: MemoryRawStore(),
        notifier: (_) {},
      );
      await reader.init();
      await reader.createProfile('Reopen');
      addTearDown(reader.close);
      const patch = {
        'privateAlerts': false,
        'nearbyOff': true,
        'directMesh': true,
        'relayOnly': true,
        'askVideo': false,
        'fullGallery': true,
        'autoUpdate': false,
        'autoVideoPreview': true,
        'readReceipts': false,
        'lockNow': true,
        'appLock': true,
      };
      await reader.saveSettings({...patch, 'backgroundRelay': false});
      expect(reader.state.settings.backgroundRelay, isTrue);
      // Simulate storage written before the switch was removed.
      await reader.db.put('kv', 'settings', {
        ...patch,
        'backgroundRelay': false,
      });
      await reader.close();
      await reader.init();
      expect(reader.state.settings.backgroundRelay, isTrue);
      final restored = await reader.db.get('kv', 'settings') as Map;
      expect(restored['backgroundRelay'], isTrue);
      for (final item in patch.entries) {
        expect(restored[item.key], item.value, reason: item.key);
        expect(reader.state.settings[item.key], item.value, reason: item.key);
      }
    },
  );
  test('notification, preview and gallery defaults are private', () {
    final s = RipploState().settings;
    expect(s.privateAlerts, isTrue);
    expect(s.askVideo, isTrue);
    expect(s.fullGallery, isFalse);
    s['privateAlerts'] = 'false';
    expect(s.privateAlerts, isTrue);
  });
  test('remove addresses and identifiers from diagnostic exports', () {
    final output = privateDiagnostic(
      'lan 192.168.3.4:42 fe80::f3%wlan0 DEADBEEF AA:BB:CC:DD:EE:FF '
      '12.12345,42.74858 https://example.test/a?token=hello name=Example',
    );
    for (final value in [
      '192.',
      'fe80',
      'wlan0',
      'DEAD',
      'FF',
      '12.12345',
      'token',
      'Example',
    ]) {
      expect(output, isNot(contains(value)));
    }
  });
  test(
    'pausing nearby ends temporary visibility and persists privacy controls',
    () async {
      final u = await fixture.user('Private');
      addTearDown(u.core.close);
      await u.core.saveSettings({'hidden': false});
      await u.core.saveSettings({
        'nearbyOff': true,
        'relayOnly': true,
        'privateAlerts': false,
        'fullGallery': true,
        'directMesh': true,
        'lockNow': true,
        'askVideo': false,
      });
      await u.core.saveSettings({'hidden': false});
      final row = await u.core.db.get('kv', 'settings') as Map;
      expect(row['hidden'], true);
      expect(row['nearbyOff'], true);
      expect(row['directMesh'], true);
      expect(row['relayOnly'], true);
      expect(row['lockNow'], true);
      expect(row['privateAlerts'], false);
      expect(row['askVideo'], false);
      expect(row['fullGallery'], true);
    },
  );
}
