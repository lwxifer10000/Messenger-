import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/contact_card_codec.dart' show deriveIds;
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/core/app_state.dart' show Chat;
import 'package:ripplo/services/app_lock.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/util/byte_encoding.dart' show b64;
import 'package:ripplo/ui/views/chat_list_view.dart';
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
  final confirmed = <String>{};
  int queries = 0;
  @override
  Future<void> setSecure(bool on) async {}

  Completer<bool>? delayed;

  @override
  bool get devCrypto => false;

  @override
  Future<bool> signalProtected(Uint8List peer) async => protected;

  @override
  Future<bool> signalSingle(Uint8List peer) {
    queries++;
    return delayed?.future ??
        Future.value(active || confirmed.contains(b64(peer)));
  }

  void changed([String? tag]) => emit('signalSessionChanged', {'tag': ?tag});
}

class _Live extends _Sessions implements SignalEvidence {
  final flags = <String, int>{};
  @override
  Future<int> signalEvidence(Uint8List peer) async => flags[b64(peer)] ?? 32;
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

  void prepareList() {
    sc = scene('chats-list');
    final state = sc.state;
    state.devCrypto = false;
    core = Core(mesh: mesh, state: state);
    for (final id in [kBobId, kCarolId]) {
      state.contact(id)!.remove('request');
    }
    mesh.confirmed.add(state.contact(kBobId)!.ik!);
  }

  String addContact(int i) {
    final key = Uint8List(33)
      ..[0] = 5
      ..[32] = i;
    final id = deriveIds(key).ripploId;
    sc.state.contacts[id] = {'id': id, 'ik': b64(key)};
    return id;
  }

  Future<void> showList(
    WidgetTester tester, {
    AppLock? lock,
    Brightness theme = Brightness.dark,
  }) async {
    await pumpScreen(
      tester,
      ChatsView(
        state: sc.state,
        sessionCore: core,
        lock: lock,
        onOpenChat: (id) => opened = id,
      ),
      theme: theme,
      scene: sc,
    );
    await flush(tester);
  }

  Finder keyFor(String id) =>
      find.descendant(of: find.byKey(ValueKey(id)), matching: badge);

  testWidgets(
    'header badges are independent, ordered, accessible and fail closed',
    (tester) async {
      final live = _Live();
      mesh = live;
      await chat(tester, name: 'Mara Alexandra Dumitrescu');
      final peer = sc.state.contact(sc.id!)!;
      final id = peer.ik!;
      Finder icon(LucideData data) => find.byWidgetPredicate(
        (w) => w is Lucide && w.icon == data && w.size == 20,
      );
      final tick = icon(LucideIcons.check);
      final shield = icon(LucideIcons.shieldCheck);
      expect(find.textContaining(t('verified')), findsNothing);
      expect(tick, findsOneWidget);
      expect(shield, findsNothing);
      expect(badge, findsNothing);
      expect(
        find.byTooltip("${t('identityConfirmed')}\n${t('method_qr')}"),
        findsOneWidget,
      );
      live.flags[id] = 51;
      live.changed();
      await flush(tester);
      final all = [tick, shield, badge];
      await expectGolden(
        tester,
        'messenger',
        'header-security',
        Brightness.dark,
      );
      for (final f in all) {
        expect(f, findsOneWidget);
        expect(
          tester.widget<Lucide>(f).color,
          tester.widget<Lucide>(tick).color,
        );
        expect(tester.getCenter(f).dy, tester.getCenter(tick).dy);
        expect(tester.getSize(f), tester.getSize(tick));
      }
      expect(tester.getCenter(tick).dx, lessThan(tester.getCenter(shield).dx));
      expect(tester.getCenter(shield).dx, lessThan(tester.getCenter(badge).dx));
      tester.view.physicalSize = const Size(640, 1360);
      await flush(tester);
      expect(tester.takeException(), isNull);
      locale.value = 'en';
      for (final value in ['none', 'unknown', '']) {
        peer.verification = value;
        await flush(tester);
        expect(tick, findsNothing);
        expect(shield, findsOneWidget);
        expect(badge, findsOneWidget);
      }
      peer.remove('verification');
      await flush(tester);
      expect(tick, findsNothing);
      for (final value in ['manual', 'nearby', 'qr']) {
        peer.verification = value;
        await flush(tester);
        expect(tick, findsOneWidget);
        expect(find.textContaining(t('verified')), findsNothing);
      }
      peer.conflict = true;
      await flush(tester);
      for (final f in all) {
        expect(f, findsNothing);
      }
      peer.conflict = false;
      peer.request = 'incoming';
      await flush(tester);
      for (final f in all) {
        expect(f, findsNothing);
      }
    },
  );

  for (final group in [false, true]) {
    testWidgets(
      'live SPQR requires every peer and both directions group=$group',
      (tester) async {
        final live = _Live();
        mesh = live;
        await chat(tester, group: group);
        final ids = group ? [kCarolId, kBobId] : [sc.id!];
        expect(
          find.byTooltip("Triple Ratchet\n${t('trWaiting')}"),
          findsNothing,
        );
        for (final id in ids) {
          final ik = sc.state.contact(id)!.ik!;
          live.flags[ik] = 33;
          live.changed(core.nodeOf(id));
          await flush(tester);
          expect(
            find.byTooltip("Triple Ratchet\n${t('trWaiting')}"),
            findsNothing,
          );
          live.flags[ik] = 35;
          live.changed(core.nodeOf(id));
          await flush(tester);
        }
        final hint = group ? 'trGroup' : 'trBoth';
        expect(find.byTooltip('Triple Ratchet\n${t(hint)}'), findsOneWidget);
        expect(badge, findsNothing);
        live.flags[sc.state.contact(ids.first)!.ik!] = 41;
        live.changed();
        await flush(tester);
        expect(
          find.byTooltip("Triple Ratchet\n${t('trMissing')}"),
          findsNothing,
        );
        live.flags.clear();
        live.changed();
        await flush(tester);
        expect(
          find.byTooltip("Triple Ratchet\n${t('trWaiting')}"),
          findsNothing,
        );
      },
    );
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

  testWidgets('group header follows the last session and hides on reset', (
    tester,
  ) async {
    await chat(tester, group: true);
    final state = sc.state;
    expect(mesh.queries, 2);
    expect(badge, findsNothing);
    for (final id in [kCarolId, kBobId]) {
      mesh.confirmed.add(state.contact(id)!.ik!);
      mesh.changed(core.nodeOf(id));
      await flush(tester);
      expect(badge, id == kBobId ? findsOneWidget : findsNothing);
    }
    expect(mesh.queries, 4);
    expect(find.byTooltip("${t('pqActive')}\n${t('pqGroup')}"), findsOneWidget);
    locale.value = 'en';
    await flush(tester);
    expect(find.byTooltip("${t('pqActive')}\n${t('pqGroup')}"), findsOneWidget);
    mesh.confirmed.remove(state.contact(kCarolId)!.ik!);
    mesh.changed(core.nodeOf(kCarolId));
    await flush(tester);
    expect(badge, findsNothing);
    expect(mesh.queries, 5);
    expect(opened, isNull);
  });

  testWidgets(
    'group key needs a complete, distinct roster with eligible contacts',
    (tester) async {
      mesh.active = true;
      await chat(tester, group: true);
      final state = sc.state;
      final group = state.chats.firstWhere((c) => c.id == kGroupId);
      expect(badge, findsOneWidget);
      for (final members in <List<Object?>?>[
        null,
        [],
        [kBobId, null],
        [kBobId, 3],
        [kBobId, kBobId],
        [kBobId, 'unknown'],
        [kBobId, state.profile!.ripploId],
      ]) {
        group.members = members;
        await flush(tester);
        expect(badge, findsNothing, reason: 'Invalid roster: $members');
      }
      group.members = [kBobId];
      await flush(tester);
      expect(badge, findsOneWidget);
      final peer = state.contact(kCarolId)!;
      final ik = peer.ik;
      peer.request = 'out';
      group.members = [kBobId, kCarolId];
      await flush(tester);
      expect(badge, findsNothing);
      peer.request = null;
      peer.conflict = true;
      await flush(tester);
      expect(badge, findsNothing);
      peer.conflict = false;
      for (final invalid in [null, 'bad!', state.contact(kBobId)!.ik]) {
        peer.put('ik', invalid);
        await flush(tester);
        expect(badge, findsNothing);
      }
      peer.put('ik', ik);
      await flush(tester);
      expect(badge, findsOneWidget);
      state.contacts.remove(kCarolId);
      await flush(tester);
      expect(badge, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'old group checks cannot restore a badge after changing the roster',
    (tester) async {
      final old = mesh.delayed = Completer<bool>();
      await chat(tester, group: true);
      final group = sc.state.chats.firstWhere((c) => c.id == kGroupId);
      expect(mesh.queries, 2);
      mesh.delayed = null;
      group.members = [kCarolId];
      await flush(tester);
      old.complete(true);
      await flush(tester);
      expect(badge, findsNothing);
      mesh.active = true;
      mesh.changed();
      await flush(tester);
      expect(badge, findsOneWidget);
      final error = mesh.delayed = Completer<bool>();
      mesh.changed(core.nodeOf(kCarolId));
      await flush(tester);
      expect(badge, findsNothing);
      error.completeError(StateError('unavailable'));
      await flush(tester);
      expect(badge, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'overlapping groups share local checks but never share a group verdict',
    (tester) async {
      prepareList();
      final state = sc.state;
      const second = 'second';
      state.chats.add(
        Chat(
          state.map({
            'id': second,
            'name': 'Friends',
            'type': 'group',
            'members': [kBobId],
          }),
        ),
      );
      await showList(tester);
      expect(mesh.queries, 2);
      expect(keyFor(kGroupId), findsNothing);
      expect(keyFor(second), findsOneWidget);
      mesh.confirmed.add(state.contact(kCarolId)!.ik!);
      mesh.changed(core.nodeOf(kCarolId));
      await flush(tester);
      expect(mesh.queries, 3);
      expect(keyFor(kGroupId), findsOneWidget);
      expect(keyFor(second), findsOneWidget);
      mesh.confirmed.clear();
      mesh.changed(core.nodeOf(kBobId));
      await flush(tester);
      expect(mesh.queries, 4);
      expect(keyFor(kGroupId), findsNothing);
      expect(keyFor(second), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(mesh.handlers['signalSessionChanged'], isEmpty);
    },
  );

  testWidgets(
    'all nineteen other members are required even if only the group is visible',
    (tester) async {
      prepareList();
      final state = sc.state;
      state.chats.removeWhere((c) => c.id != kGroupId);
      final group = state.chats.single;
      final ids = <String>[];
      for (var i = 0; i < maxGroup - 1; i++) {
        ids.add(addContact(i));
        if (i < maxGroup - 2) mesh.confirmed.add(state.contact(ids.last)!.ik!);
      }
      group.members = ids;
      group.name = 'Drumeții cu colegii de la facultate și prietenii lor';
      group.put('pinned', true);
      group.put('announcements', true);
      await showList(tester, theme: Brightness.light);
      expect(mesh.queries, maxGroup - 1);
      expect(badge, findsNothing);
      mesh.confirmed.add(state.contact(ids.last)!.ik!);
      mesh.changed(core.nodeOf(ids.last));
      tester.view.physicalSize = const Size(640, 1400);
      await flush(tester);
      expect(mesh.queries, maxGroup);
      expect(keyFor(kGroupId), findsOneWidget);
      expect(
        tester.getTopRight(find.text(group.name)).dx,
        lessThan(tester.getTopLeft(badge).dx),
      );
      group.members = [...ids, kBobId];
      await flush(tester);
      expect(badge, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('group options use the same live checks as the header', (
    tester,
  ) async {
    mesh.active = true;
    await chat(tester, group: true);
    final group = sc.state.chats.firstWhere((c) => c.id == kGroupId);
    expect(badge, findsOneWidget);
    await tester.tap(find.text(group.name).first);
    await tester.pumpAndSettle();
    expect(find.byType(SessionKeyBadge), findsNWidgets(2));
    expect(badge, findsNWidgets(2));
    expect(mesh.queries, 2);
    mesh.active = false;
    mesh.changed(core.nodeOf(kCarolId));
    await flush(tester);
    expect(mesh.queries, 3);
    expect(badge, findsNothing);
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

  testWidgets(
    'list keeps the key on its own direct row and reacts without opening the chat',
    (tester) async {
      prepareList();
      await showList(tester);
      final state = sc.state;
      expect(mesh.queries, 2);
      expect(badge, findsOneWidget);
      expect(keyFor(kBobId), findsOneWidget);
      expect(keyFor(kGroupId), findsNothing);
      expect(keyFor(kCarolId), findsNothing);
      final first = state.chats.firstWhere((c) => c.id == kBobId);
      first.unread = 12;
      first.lastText = 'Updated';
      await flush(tester);
      expect(mesh.queries, 2);
      mesh.confirmed.add(state.contact(kCarolId)!.ik!);
      mesh.changed(core.nodeOf(kCarolId));
      await flush(tester);
      expect(mesh.queries, 3);
      expect(badge, findsNWidgets(3));
      expect(keyFor(kGroupId), findsOneWidget);
      mesh.confirmed.remove(state.contact(kBobId)!.ik!);
      mesh.changed(core.nodeOf(kBobId));
      await flush(tester);
      expect(mesh.queries, 4);
      expect(badge, findsOneWidget);
      expect(keyFor(kCarolId), findsOneWidget);
      expect(opened, isNull);
      await tester.tap(keyFor(kCarolId));
      expect(opened, kCarolId);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(mesh.handlers['signalSessionChanged'], isEmpty);
    },
  );

  testWidgets('pinned, filtered and archived rows never inherit another key', (
    tester,
  ) async {
    prepareList();
    final bob = sc.state.chats.firstWhere((c) => c.id == kBobId);
    final carol = sc.state.chats.firstWhere((c) => c.id == kCarolId);
    await showList(tester);
    carol.put('pinned', true);
    await flush(tester);
    expect(keyFor(kBobId), findsOneWidget);
    expect(keyFor(kCarolId), findsNothing);
    await tester.enterText(find.byType(EditableText), carol.name);
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    expect(keyFor(kBobId), findsOneWidget);
    bob.put('pinned', true);
    await flush(tester);
    expect(keyFor(kBobId), findsOneWidget);
    bob.put('archived', true);
    await flush(tester);
    expect(badge, findsNothing);
    await tester.tap(find.text(t('archivedChats')));
    await tester.pumpAndSettle();
    expect(keyFor(kBobId), findsOneWidget);
    expect(keyFor(kCarolId), findsNothing);
  });

  testWidgets(
    'list hides the key during lock, conflict, requests and replacement of identity',
    (tester) async {
      prepareList();
      final state = sc.state;
      final lock = AppLock(
        mesh: mesh,
        state: state,
        saveSettings: (_) async {},
      );
      addTearDown(lock.dispose);
      final bob = state.contact(kBobId)!;
      await showList(tester, lock: lock);
      expect(badge, findsOneWidget);
      final reload = Completer<void>();
      final done = lock.restoreProfile(() => reload.future);
      await flush(tester);
      expect(badge, findsNothing);
      expect(mesh.handlers['signalSessionChanged'], isEmpty);
      reload.complete();
      await done;
      await flush(tester);
      expect(keyFor(kBobId), findsOneWidget);
      bob.conflict = true;
      await flush(tester);
      expect(badge, findsNothing);
      bob.conflict = false;
      bob.request = 'out';
      await flush(tester);
      expect(badge, findsNothing);
      bob.request = null;
      await flush(tester);
      expect(keyFor(kBobId), findsOneWidget);
      bob.put('ik', state.contact(kCarolId)!.ik);
      await flush(tester);
      expect(badge, findsNothing);
    },
  );

  testWidgets(
    'long list mounts checks near the viewport and keeps the key clear of unread counts',
    (tester) async {
      prepareList();
      final state = sc.state;
      final first = state.chats.firstWhere((c) => c.id == kBobId);
      first.name = 'Alexandru Florin Dumitrescu';
      first.unread = 123;
      for (var i = 0; i < 80; i++) {
        final id = addContact(i);
        state.chats.add(
          Chat(state.map({'id': id, 'name': 'Person $i', 'type': 'direct'})),
        );
      }
      await showList(tester, theme: Brightness.light);
      tester.view.physicalSize = const Size(640, 1400);
      await flush(tester);
      expect(mesh.queries, lessThan(30));
      expect(keyFor(kBobId), findsOneWidget);
      expect(
        tester.getTopRight(find.text(first.name)).dx,
        lessThan(tester.getTopLeft(badge).dx),
      );
      expect(
        tester.getTopRight(badge).dx,
        lessThan(tester.getTopLeft(find.text('123')).dx),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      expect(mesh.handlers['signalSessionChanged']!.length, lessThan(30));

      // The field can be disposed while the list is scrolled. The visible
      // query and the active filter must still agree when it comes back.
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(keyFor(kBobId), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Person');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      scroll.jumpTo(1800);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('Person'), findsOneWidget);
      expect(find.text(first.name), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
