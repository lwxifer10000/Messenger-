import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/inbox_startup.dart';

import 'fake_mesh.dart';

class _Interrupted extends FakeMesh {
  int attempts = 0;
  @override
  Future<Map<String, String>> checkPermissions() async {
    if (++attempts == 1) throw StateError('channel unavailable');
    return super.checkPermissions();
  }
}

void main() {
  testWidgets(
    'authorization can arrive late but explicit denial ends startup',
    (tester) async {
      final bridge = FakeMesh();
      final pending = authorizeInbox(bridge);
      await tester.pump();
      bridge.permissions = {'inboxResume': 'authorized'};
      await tester.pump(const Duration(seconds: 1));
      expect(await pending, true);
      bridge.permissions = {'inboxResume': 'denied'};
      expect(await authorizeInbox(bridge), false);
      expect(bridge.calls.length, 3);
    },
  );
  test('ordinary permissions alone never authorize service startup', () async {
    final bridge = FakeMesh()
      ..permissions = {
        'bluetooth': 'granted',
        'wifi': 'granted',
        'notifications': 'granted',
      };
    expect(await authorizeInbox(bridge), isFalse);
    bridge.permissions = {'bluetooth': 'denied', 'inboxResume': 'authorized'};
    expect(await authorizeInbox(bridge), isTrue);
    expect(bridge.calls, ['check', 'check', 'check', 'check']);
    expect(await authorizeInbox(FakeMesh(isNative: false)), isFalse);
  });
  testWidgets(
    'a temporary channel failure retries without a permission request',
    (tester) async {
      final bridge = _Interrupted()
        ..permissions = {'inboxResume': 'authorized'};
      final pending = authorizeInbox(bridge);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(await pending, isTrue);
      expect(bridge.attempts, 2);
      expect(bridge.calls, ['check']);
    },
  );
  testWidgets('window work waits until the existing engine is adopted', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    var count = 0;
    final pending = waitForInboxWindow().then((_) => count++);
    await tester.pump(const Duration(minutes: 2));
    expect(count, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pending;
    expect(count, 1);
    await waitForInboxWindow();
  });
}
