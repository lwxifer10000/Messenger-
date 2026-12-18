import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/session_key_badge.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/conversation_view.dart';

import 'core_msgs_test.dart' show FakeMesh, nodes;
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

class _Sessions extends FakeMesh
    implements SignalPreKeys, SignalSessionUpgrade {
  bool protected = true;
  bool active = false;
  int queries = 0;
  Completer<bool>? delayed;

  @override
  bool get devCrypto => false;

  @override
  Future<bool> signalProtected(Uint8List peer) async => protected;

  @override
  Future<bool> signalSingle(Uint8List peer) {
    queries++;
    return delayed?.future ?? Future.value(active);
  }

  void changed([String? tag]) => emit('signalSessionChanged', {'tag': ?tag});
}

void main() {
  setUpAll(setUpGoldens);
  late _Sessions mesh;
  late Core core;
  late Scene sc;
  String? opened;
  final badge = find.byWidgetPredicate(
    (w) => w is Lucide && w.icon == LucideIcons.keyRound,
  );

  setUp(() {
    nodes.clear();
    locale.value = 'ro';
    mesh = _Sessions();
    opened = null;
  });

  Future<void> chat(
    WidgetTester tester, {
    bool group = false,
    bool light = false,
    String name = 'Mara',
  }) async {
    sc = scene(group ? 'chat-group' : 'chat-empty');
    final state = sc.state;
    state.devCrypto = false;
    core = Core(mesh: mesh, state: state);
    if (!group) {
      final peer = state.contact(sc.id!)!;
      peer.name = name;
      peer.verification = 'qr';
      peer.remove('request');
      state.chats.firstWhere((c) => c.id == sc.id).name = name;
    }
    await pumpScreen(
      tester,
      ChatView(
        id: sc.id!,
        state: state,
        callCore: core,
        live: false,
        onOpenContact: (id) => opened = id,
      ),
      theme: light ? Brightness.light : Brightness.dark,
      scene: sc,
    );
    await tester.pump();
  }

  Future<void> flush(WidgetTester tester) async {
    // FakeMesh dispatches events with Timer.run.
    await tester.pump(Duration.zero);
    await tester.pump();
  }

  testWidgets(
    'one-time key appears live, is separate from identity and links to the profile',
    (tester) async {
      await chat(tester);
      expect(badge, findsNothing);
      expect(mesh.queries, 1);
      mesh.active = true;
      mesh.changed('another-peer');
      await flush(tester);
      expect(mesh.queries, 1);
      mesh.changed(core.nodeOf(sc.id!));
      await flush(tester);
      expect(badge, findsOneWidget);
      expect(
        tester.getTopLeft(badge).dx,
        greaterThan(tester.getTopRight(find.text('Mara')).dx),
      );
      expect(
        find.byTooltip("${t('pqActive')}\n${t('pqSingle')}"),
        findsOneWidget,
      );
      await tester.tap(badge);
      expect(opened, sc.id);
      locale.value = 'en';
      sc.state.contact(sc.id!)!.verification = 'none';
      await flush(tester);
      expect(
        find.byTooltip("${t('pqActive')}\n${t('pqSingle')}"),
        findsOneWidget,
      );
      expect(mesh.queries, 2);
      mesh.protected = false;
      mesh.changed();
      await flush(tester);
      expect(badge, findsNothing);
    },
  );

  testWidgets('stale completions and native errors do not display a key', (
    tester,
  ) async {
    final old = mesh.delayed = Completer<bool>();
    await chat(tester);
    expect(badge, findsNothing);
    mesh.delayed = null;
    mesh.changed();
    await flush(tester);
    old.complete(true);
    await flush(tester);
    expect(badge, findsNothing);
    mesh.active = true;
    mesh.changed();
    await flush(tester);
    expect(badge, findsOneWidget);
    final error = mesh.delayed = Completer<bool>();
    mesh.changed();
    await flush(tester);
    expect(badge, findsNothing);
    error.completeError(StateError('locked'));
    await flush(tester);
    expect(badge, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(mesh.handlers['signalSessionChanged'], isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'no positive marker for pending or conflicting contacts or development crypto',
    (tester) async {
      mesh.active = true;
      await chat(tester);
      expect(badge, findsOneWidget);
      final peer = sc.state.contact(sc.id!)!;
      peer.conflict = true;
      await flush(tester);
      expect(badge, findsNothing);
      peer.conflict = false;
      peer.request = 'in';
      await flush(tester);
      expect(badge, findsNothing);
      peer.request = null;
      sc.state.devCrypto = true;
      await flush(tester);
      expect(badge, findsNothing);
      expect(mesh.queries, 1);
    },
  );

  testWidgets('resume rechecks locally without a chat event', (tester) async {
    mesh.active = true;
    await chat(tester);
    expect(badge, findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    mesh.active = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await flush(tester);
    expect(mesh.queries, 2);
    expect(badge, findsNothing);
  });

  testWidgets('no per-contact status in a group', (tester) async {
    mesh.active = true;
    await chat(tester, group: true);
    expect(find.byType(SessionKeyBadge), findsNothing);
    expect(mesh.queries, 0);
  });

  testWidgets('long names remain truncated before the key on narrow screens', (
    tester,
  ) async {
    mesh.active = true;
    const name = 'Alexandru Florin Dumitrescu';
    await chat(tester, light: true, name: name);
    tester.view.physicalSize = const Size(640, 1400);
    await flush(tester);
    expect(badge, findsOneWidget);
    expect(
      tester.getTopRight(find.text(name)).dx,
      lessThan(tester.getTopLeft(badge).dx),
    );
    expect(tester.takeException(), isNull);
  });
}
