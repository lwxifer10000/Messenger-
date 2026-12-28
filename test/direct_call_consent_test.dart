import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show Mesh;
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/direct_call_consent.dart';

import 'support/pump_screen.dart';

class _Device extends Fake implements Mesh {
  bool locked = false;
  @override
  Future<bool> isLocked() async => locked;
}

class _Rtc extends Fake implements SimplexCalls {
  @override
  Future<bool> Function(List<String>)? approveDirectCall;
}

class _Core extends Fake implements Core {
  @override
  final state = RipploState()
    ..ready = true
    ..contacts = {
      'a': {'id': 'a', 'name': 'Mara'},
      'b': {'id': 'b', 'name': 'Ioana'},
    };

  @override
  final _Device mesh = _Device();

  @override
  SimplexCalls rtc = _Rtc();

  @override
  bool get profileIncomplete => false;

  @override
  Contact? contactOf(String? id) => id == null ? null : state.contact(id);
}

void main() {
  setUpAll(setUpGoldens);
  testWidgets('One tap only for unlocked verified outgoing individual calls', (tester) async {
    final core = _Core();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    core.state.contact('a')!.verification = 'qr';
    core.state.call = {'peer': 'a', 'id': 'test', 'dir': 'out', 'status': 'ringing'};
    await pumpScreen(tester, DirectCallConsent(core: core, rtc: core.rtc),
        theme: Brightness.dark);
    final ask = core.rtc.approveDirectCall!;
    for (final profile in ['balanced', 'performance']) {
      core.state.settings['securityProfile'] = profile;
      expect(await ask(['a']), isTrue);
      expect(find.text(t('directCallAllow')), findsNothing);
    }
    core.mesh.locked = true;
    expect(await ask(['a']), isFalse);
    core.mesh.locked = false;
    core.state.settings['securityProfile'] = 'maximum';
    final answer = ask(['a']);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });
  testWidgets(
    'Maximum asks the named peers for this call only and closes on lock',
    (tester) async {
      final core = _Core();
      locale.value = 'ro';
      core.state.settings['securityProfile'] = 'maximum';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpScreen(
        tester,
        DirectCallConsent(core: core, rtc: core.rtc),
        theme: Brightness.dark,
      );
      final ask = core.rtc.approveDirectCall!;
      final first = ask(['a', 'b']);
      await tester.pumpAndSettle();
      expect(find.text('Mara, Ioana'), findsOneWidget);
      expect(find.text(t('directCallTor')), findsOneWidget);
      expect(await ask(['a']), isFalse);
      await tester.tap(find.text(t('directCallAllow')));
      await tester.pumpAndSettle();
      expect(await first, isTrue);
      final second = ask(['a']);
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(await second, isFalse);
      core.mesh.locked = true;
      expect(await ask(['a']), isFalse);
      core.mesh.locked = false;
      final third = ask(['b']);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(await third, isFalse);
      expect(await ask(['a']), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(core.rtc.approveDirectCall, isNull);
    },
  );
}
