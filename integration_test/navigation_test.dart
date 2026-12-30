// Host integration test. Use the same memory-only mesh and app shell as smoke
// tests, with no user profile, phone permissions or network access.
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/app_shell.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';
import 'package:ripplo/ui/views/settings_view.dart';

import '../test/app_smoke_test.dart' show pumpApp, tabIcon;
import '../test/support/fixtures.dart' show scene;
import '../test/support/pump_screen.dart' show setUpGoldens;

void main() {
  setUpAll(setUpGoldens);
  testWidgets('221 navigate, return to chats, lock and reject a stale tap', (tester) async {
    final s = scene('chats-list');
    final router = await pumpApp(tester, s);
    for (final index in [1, 2, 3]) {
      await tester.tap(tabIcon(index));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(find.byType(SettingsView), findsOneWidget);
    for (final path in ['/people', '/calls', '/']) {
      router.back();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(router.location, path);
    }
    expect(find.byType(ChatsView), findsOneWidget);
    final oldTarget = tester.getCenter(find.text('Bob').first);
    final app = tester.widget<RipploApp>(find.byType(RipploApp));
    s.state.settings.appLock = true;
    app.lock.away();
    await tester.pump(const Duration(seconds: 31));
    await tester.pump();
    expect(app.lock.showLock, isTrue);
    expect(find.semantics.byLabel(RegExp('Bob')), findsNothing);
    await tester.tapAt(oldTarget);
    await tester.pump();
    expect(router.location, '/');
  });
}
