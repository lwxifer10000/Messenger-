import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/ui/components/call_overlay.dart';
import 'package:ripplo/ui/views/nearby_people_view.dart';
import 'package:ripplo/util/js_compat.dart' as js;

import 'services/fake_mesh.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  testWidgets('people refresh pauses off route and in background', (
    tester,
  ) async {
    final radarState = RipploState();
    final mesh = FakeMesh();
    bridge.mesh = mesh;
    int reads() => mesh.calls.where((name) => name == 'getNeighbors').length;
    await pumpScreen(
      tester,
      PeopleView(state: radarState),
      theme: Brightness.light,
    );
    await tester.pump(const Duration(seconds: 3));
    expect(reads(), 0);
    await tester.tap(find.byKey(const ValueKey('people.radar')));
    await tester.pump();
    expect(reads(), 1);
    await tester.pump(const Duration(seconds: 14));
    expect(reads(), 1);
    await tester.pump(const Duration(seconds: 1));
    expect(reads(), 2);
    mesh.notifyNeighbors();
    mesh.notifyNeighbors();
    await tester.pump(const Duration(milliseconds: 400));
    expect(reads(), 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    mesh.notifyNeighbors();
    await tester.pump(const Duration(seconds: 32));
    expect(reads(), 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(reads(), 4);
    final nav = Navigator.of(tester.element(find.byType(PeopleView)));
    nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 32));
    expect(reads(), 4);
    nav.pop();
    await tester.pumpAndSettle();
    expect(reads(), 5);
    radarState.settings['nearbyOff'] = true;
    await tester.pump();
    mesh.notifyNeighbors();
    await tester.pump(const Duration(seconds: 32));
    expect(reads(), 5);
    radarState.settings['nearbyOff'] = false;
    await tester.pump();
    expect(reads(), 6);
    await tester.tap(find.byKey(const ValueKey('people.back')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(reads(), 6);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('call clock stops when hidden and catches up on resume', (
    tester,
  ) async {
    final s = scene('call-active');
    await pumpScreen(
      tester,
      CallOverlay(state: s.state, onRing: (_) {}, onKeepAwake: (_) {}),
      theme: Brightness.dark,
      scene: s,
    );
    var reads = 0;
    var now = s.nowMs;
    js.now = () {
      reads++;
      return now;
    };
    now += 1000;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1:24'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final before = reads;
    now += 12000;
    await tester.pump(const Duration(seconds: 12));
    expect(reads, before);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('1:36'), findsOneWidget);
    s.state.call = null;
    await tester.pumpAndSettle();
    final ended = reads;
    await tester.pump(const Duration(seconds: 10));
    expect(reads, ended);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
