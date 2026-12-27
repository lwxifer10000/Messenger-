import 'simplex_test.dart' show Mailbox;
import 'internet_routes_test.dart' show StableMesh;
import 'package:ripplo/data/app_database.dart' show MemoryRawStore;
import 'package:ripplo/simplex/tor.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/contact_card_codec.dart' show deriveIds;
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/core/app_state.dart' show Chat;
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
  Finder icon(LucideData data) => find.byWidgetPredicate(
    (w) => w is Lucide && w.icon == data && w.size == 17,
  );
  final keyIcon = icon(LucideIcons.keyRound);
  final badge = find.byWidgetPredicate(
    (w) =>
        w is Lucide &&
        w.icon == LucideIcons.keyRound &&
        w.size == 17 &&
        (w.color == RipploColors.darkOk || w.color == RipploColors.lightOk),
  );
  void expectCleanList() {
    expect(find.byType(SessionKeyBadge), findsNothing);
    for (final icon in [
      LucideIcons.keyRound,
      LucideIcons.check,
      LucideIcons.circleQuestion,
      LucideIcons.shieldAlert,
      LucideIcons.shieldQuestion,
      LucideIcons.shieldCheck,
    ]) {
      expect(
        find.byWidgetPredicate((w) => w is Lucide && w.icon == icon),
        findsNothing,
      );
    }
    expect(mesh.queries, 0);
    expect(mesh.handlers['signalSessionChanged'] ?? [], isEmpty);
  }

  setUp(() {
    nodes.clear();
    locale.value = 'ro';
    mesh = _Sessions();
    opened = null;
  });

  final monitor = find.byKey(const ValueKey('security-monitor'));
  Future<void> details(WidgetTester tester) async {
    expect(monitor, findsOneWidget);
    expect(keyIcon, findsNothing);
    await tester.tap(monitor);
    await tester.pumpAndSettle();
    expect(find.text(t('monitorTitle')), findsOneWidget);
  }

  Future<void> chat(
    WidgetTester tester, {
    bool group = false,
    bool light = false,
    bool expand = true,
    bool tor = false,
    String name = 'Mara',
  }) async {
    sc = scene(group ? 'chat-group' : 'chat-empty');
    final state = sc.state;
    state.devCrypto = false;
    state.insecureStorage = false;
    core = Core(
      mesh: mesh,
      state: state,
      torGateway: tor ? const AndroidTor() : null,
    );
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
    if (expand) await details(tester);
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
    Brightness theme = Brightness.dark,
  }) async {
    await pumpScreen(
      tester,
      ChatsView(state: sc.state, onOpenChat: (id) => opened = id),
      theme: theme,
      scene: sc,
    );
    await flush(tester);
  }

  for (final group in [false, true]) {
    testWidgets('accessibility opens only the security monitor, group=$group', (
      tester,
    ) async {
      await chat(tester, group: group, expand: false);
      tester.semantics.tap(
        find.semantics.byLabel(RegExp('^${RegExp.escape(t('monitorTitle'))}')),
      );
      await tester.pumpAndSettle();
      expect(find.text(t('monitorTitle')), findsOneWidget);
      expect(opened, isNull);
    });
  }

  testWidgets(
    'monitor explains evidence and previews a global policy without silently changing it',
    (tester) async {
      await chat(tester, group: true);
      expect(find.text(t('monitorLocal')), findsOneWidget);
      final tile = find.text('Signal E2EE');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text(t('monitorSignal')), findsOneWidget);
      final choice = find.byKey(const ValueKey('profile-maximum'));
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(find.text(t('monitor_maximum')), findsOneWidget);
      expect(find.text(t('monitorApply')), findsOneWidget);
      expect(core.state.settings.maximum, false);
    },
  );

  testWidgets(
    'profile controls are independent before Apply and can be reset',
    (tester) async {
      final app = Core(
        mesh: StableMesh(),
        raw: MemoryRawStore(),
        mobileFactory: () async => Mailbox(),
        notifier: (_) {},
      );
      await tester.runAsync(() async {
        await app.init();
        await app.createProfile('Ana');
      });
      try {
        await pumpScreen(
          tester,
          SingleChildScrollView(child: SecurityProfiles(app)),
          theme: Brightness.dark,
        );
        Finder toggle(String profile) =>
            find.byKey(ValueKey('route-$profile-nostr'));
        expect(tester.widget<RSwitch>(toggle('balanced')).value, true);
        await tester.tap(find.byKey(const ValueKey('profile-maximum')));
        await tester.pumpAndSettle();
        await tester.tap(toggle('maximum'));
        await tester.pumpAndSettle();
        expect(tester.widget<RSwitch>(toggle('maximum')).value, false);
        expect(app.mobile.nostrEnabled, true);
        await tester.tap(find.text(t('routeReset')));
        await tester.pumpAndSettle();
        expect(tester.widget<RSwitch>(toggle('maximum')).value, true);
        expect(app.state.settings.maximum, false);
      } finally {
        await tester.runAsync(app.close);
      }
    },
  );

  testWidgets('Maximum preview requires Tor without a separate switch', (
    tester,
  ) async {
    await chat(tester, tor: true);
    final choice = find.byKey(const ValueKey('profile-maximum'));
    await tester.ensureVisible(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('tor-smp'));
    expect(toggle, findsNothing);
    expect(find.text(t('torConsent')), findsOneWidget);
    expect(find.byKey(const ValueKey('tor-onion')), findsOneWidget);
    final bridges = find.byKey(const ValueKey('tor-bridges'));
    await tester.ensureVisible(bridges);
    await tester.pumpAndSettle();
    await tester.tap(bridges);
    await tester.pumpAndSettle();
    expect(find.text(t('webHint')), findsNothing);
    expect(find.textContaining('webtunnel …'), findsNothing);
    expect(find.text(t('snowConsent')), findsOneWidget);
    expect(core.state.settings.torSnowflake, false);
    expect(find.byKey(const ValueKey('tor-snowflake')), findsOneWidget);
    expect(core.state.settings.torBridges, false);
    expect(core.state.settings.torSmp, false);
    expect(tester.takeException(), isNull);
  });
  for (final theme in [Brightness.dark, Brightness.light]) {
    testWidgets('capsule colors, frame and live transitions on ${theme.name}', (
      tester,
    ) async {
      final light = theme == Brightness.light;
      final live = _Live();
      mesh = live;
      await chat(tester, light: light, name: 'Vivian');
      final peer = sc.state.contact(sc.id!)!;
      final ok = light ? RipploColors.lightOk : RipploColors.darkOk;
      final warn = light ? RipploColors.lightWarn : RipploColors.darkWarn;
      final danger = light ? RipploColors.lightDanger : RipploColors.darkDanger;
      final muted = light ? const Color(0xff727985) : const Color(0xffa3abb6);
      const tick = LucideIcons.check, question = LucideIcons.circleQuestion;
      const waiting = LucideIcons.shieldQuestion,
          confirmed = LucideIcons.shieldCheck;
      // Use one open chat throughout, including conflict and recovery.
      for (final (
            variant,
            method,
            flags,
            identity,
            a,
            shield,
            b,
            keyColor,
            frame,
          )
          in [
            (
              'waiting',
              'none',
              32,
              question,
              warn,
              waiting,
              muted,
              muted,
              warn,
            ),
            ('identity', 'none', 51, question, warn, confirmed, ok, ok, warn),
            (
              'missing',
              'qr',
              57,
              tick,
              ok,
              LucideIcons.shieldAlert,
              warn,
              ok,
              warn,
            ),
            ('single', 'qr', 35, tick, ok, confirmed, ok, muted, muted),
            ('active', 'qr', 51, tick, ok, confirmed, ok, ok, ok),
            (
              'conflict',
              'qr',
              51,
              LucideIcons.circleAlert,
              danger,
              waiting,
              muted,
              muted,
              danger,
            ),
            ('recovered', 'qr', 51, tick, ok, confirmed, ok, ok, ok),
          ]) {
        peer.verification = method;
        peer.conflict = variant == 'conflict';
        live.flags[peer.ik!] = flags;
        live.changed();
        await flush(tester);
        await flush(tester);
        for (final (symbol, expected) in [
          (icon(identity), a),
          (icon(shield), b),
          (keyIcon, keyColor),
        ]) {
          expect(
            tester.widget<Lucide>(symbol).color,
            expected,
            reason: variant,
          );
        }
        final box = find.ancestor(
          of: keyIcon,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).border?.top.width == .75,
          ),
        );
        final style =
            tester.widget<DecoratedBox>(box).decoration as BoxDecoration;
        expect(
          style.border!.top.color.withValues(alpha: 1),
          frame,
          reason: variant,
        );
        expect(tester.getSize(box).width, closeTo(90.4, .01));
        expect(tester.getSize(box).height, 25);
        if (variant != 'recovered') {
          await expectGolden(tester, 'security', variant, theme);
        }
      }
    });
  }

  testWidgets(
    'monitor badges are independent, ordered, accessible and fail closed',
    (tester) async {
      final live = _Live();
      mesh = live;
      await chat(tester, name: 'Mara Alexandra Dumitrescu', expand: false);
      await expectGolden(
        tester,
        'messenger',
        'header-security',
        Brightness.dark,
      );
      await details(tester);
      final peer = sc.state.contact(sc.id!)!;
      final id = peer.ik!;
      final tick = icon(LucideIcons.check);
      final shield = icon(LucideIcons.shieldCheck);
      expect(find.text(t('verified')), findsNothing);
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
      expect(
        tester.getBottomLeft(find.text(peer.name)).dy,
        lessThanOrEqualTo(tester.getTopLeft(tick).dy),
      );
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
        expect(find.text(t('verified')), findsNothing);
      }
      peer.conflict = true;
      await flush(tester);
      for (final f in all) {
        expect(f, findsNothing);
      }
      expect(icon(LucideIcons.circleAlert), findsOneWidget);
      expect(icon(LucideIcons.shieldQuestion), findsOneWidget);
      expect(find.byTooltip(t('conflictWarning')), findsOneWidget);
      peer.conflict = false;
      peer.request = 'incoming';
      await flush(tester);
      for (final f in all) {
        expect(f, findsNothing);
      }
    },
  );

  testWidgets(
    'a different chat never inherits a green capsule, even on a late event',
    (tester) async {
      final live = _Live();
      mesh = live;
      prepareList();
      final bob = sc.state.contact(kBobId)!;
      final carol = sc.state.contact(kCarolId)!;
      bob.verification = 'manual';
      carol.verification = 'none';
      live.flags[bob.ik!] = 51;
      Future<void> open(String id) async {
        await pumpScreen(
          tester,
          ChatView(
            key: ValueKey(id),
            id: id,
            state: sc.state,
            callCore: core,
            live: false,
          ),
          theme: Brightness.dark,
          scene: sc,
        );
        await flush(tester);
        await details(tester);
      }

      await open(kBobId);
      expect(badge, findsOneWidget);
      expect(icon(LucideIcons.check), findsOneWidget);
      expect(icon(LucideIcons.shieldCheck), findsOneWidget);
      await open(kCarolId);
      live.changed(core.nodeOf(kBobId));
      await flush(tester);
      expect(badge, findsNothing);
      expect(icon(LucideIcons.circleQuestion), findsOneWidget);
      expect(icon(LucideIcons.shieldQuestion), findsOneWidget);
      live.flags[carol.ik!] = 35;
      live.changed(core.nodeOf(kCarolId));
      await flush(tester);
      expect(icon(LucideIcons.shieldCheck), findsOneWidget);
      expect(icon(LucideIcons.circleQuestion), findsOneWidget);
      expect(badge, findsNothing);
      await open(kBobId);
      expect(badge, findsOneWidget);
      expect(icon(LucideIcons.check), findsOneWidget);
      expect(icon(LucideIcons.shieldCheck), findsOneWidget);
    },
  );

  testWidgets(
    'every pair of SPQR observations is independent of one-time key evidence',
    (tester) async {
      final live = _Live();
      mesh = live;
      await chat(tester);
      final ik = sc.state.contact(sc.id!)!.ik!;
      for (final sent in [0, 1, 4]) {
        for (final received in [0, 2, 8]) {
          for (final single in [false, true]) {
            live.flags[ik] = 32 | sent | received | (single ? 16 : 0);
            live.changed();
            await flush(tester);
            final shield = sent == 4 || received == 8
                ? LucideIcons.shieldAlert
                : sent == 1 && received == 2
                ? LucideIcons.shieldCheck
                : LucideIcons.shieldQuestion;
            expect(icon(shield), findsOneWidget);
            expect(badge, single ? findsOneWidget : findsNothing);
            expect(icon(LucideIcons.check), findsOneWidget);
          }
        }
      }
      for (final invalid in [-1, 0, 3, 16, 19, 31, 64, 115]) {
        live.flags[ik] = invalid;
        live.changed();
        await flush(tester);
        expect(badge, findsNothing);
        expect(icon(LucideIcons.shieldQuestion), findsOneWidget);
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
          findsOneWidget,
        );
        for (final id in ids) {
          final ik = sc.state.contact(id)!.ik!;
          live.flags[ik] = 33;
          live.changed(core.nodeOf(id));
          await flush(tester);
          expect(
            find.byTooltip("Triple Ratchet\n${t('trWaiting')}"),
            findsOneWidget,
          );
          live.flags[ik] = 35;
          live.changed(core.nodeOf(id));
          await flush(tester);
        }
        final hint = group ? 'trGroup' : 'trBoth';
        expect(find.byTooltip('Triple Ratchet\n${t(hint)}'), findsOneWidget);
        expect(badge, findsNothing);
        expect(keyIcon, findsOneWidget);
        expect(
          find.byTooltip(t(group ? 'pqGroupPending' : 'pqSinglePending')),
          findsOneWidget,
        );
        if (group) {
          expect(icon(LucideIcons.check), findsNothing);
          expect(icon(LucideIcons.circleQuestion), findsNothing);
        }
        live.flags[sc.state.contact(ids.first)!.ik!] = 41;
        live.changed();
        await flush(tester);
        expect(
          find.byTooltip("Triple Ratchet\n${t('trMissing')}"),
          findsOneWidget,
        );
        live.flags.clear();
        live.changed();
        await flush(tester);
        expect(
          find.byTooltip("Triple Ratchet\n${t('trWaiting')}"),
          findsOneWidget,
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
        greaterThan(tester.getTopLeft(find.text('Mara')).dx),
      );
      expect(
        find.byTooltip("${t('pqActive')}\n${t('pqSingle')}"),
        findsOneWidget,
      );
      await tester.tap(badge);
      expect(opened, sc.id);
      await tester.pumpAndSettle();
      await details(tester);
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
    'a pinned group and a second group with shared members need no list checks',
    (tester) async {
      prepareList();
      final state = sc.state;
      state.chats.firstWhere((c) => c.id == kGroupId).put('pinned', true);
      state.chats.add(
        Chat(
          state.map({
            'id': 'second',
            'name': 'Friends',
            'type': 'group',
            'members': [kBobId],
          }),
        ),
      );
      await showList(tester);
      expect(find.text('Friends'), findsOneWidget);
      expectCleanList();
      mesh.confirmed.add(state.contact(kCarolId)!.ik!);
      mesh.changed(core.nodeOf(kCarolId));
      await flush(tester);
      expectCleanList();
      await tester.tap(find.text('Friends'));
      expect(opened, 'second');
    },
  );

  testWidgets(
    'all nineteen other members are required even if only the group is visible',
    (tester) async {
      await chat(tester, group: true, light: true);
      final state = sc.state;
      final group = state.chats.firstWhere((c) => c.id == kGroupId);
      final before = mesh.queries;
      final ids = <String>[];
      for (var i = 0; i < maxGroup - 1; i++) {
        ids.add(addContact(i));
        if (i < maxGroup - 2) mesh.confirmed.add(state.contact(ids.last)!.ik!);
      }
      group.members = ids;
      group.name = 'Drumeții cu colegii de la facultate și prietenii lor';
      group.put('pinned', true);
      group.put('announcements', true);
      await flush(tester);
      expect(mesh.queries, before + maxGroup - 1);
      expect(badge, findsNothing);
      mesh.confirmed.add(state.contact(ids.last)!.ik!);
      mesh.changed(core.nodeOf(ids.last));
      tester.view.physicalSize = const Size(640, 1400);
      await flush(tester);
      expect(mesh.queries, before + maxGroup);
      expect(badge, findsOneWidget);
      expect(
        tester.getRect(find.text(group.name)).overlaps(tester.getRect(monitor)),
        isFalse,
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
    await chat(tester, group: true, expand: false);
    final group = sc.state.chats.firstWhere((c) => c.id == kGroupId);
    expect(monitor, findsOneWidget);
    expect(badge, findsNothing);
    await tester.tap(find.text(group.name).first);
    await tester.pumpAndSettle();
    expect(find.byType(SessionKeyBadge), findsNWidgets(2));
    expect(monitor, findsNWidgets(2));
    expect(badge, findsNothing);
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
    final title = tester.getRect(find.text(name));
    expect(title.overlaps(tester.getRect(monitor)), isFalse);
    expect(title.width, greaterThan(60));
    expect(tester.getRect(monitor).right, lessThan(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'direct rows keep previews and unread counts without security icons',
    (tester) async {
      prepareList();
      await showList(tester);
      expectCleanList();
      final row = sc.state.chats.firstWhere((c) => c.id == kBobId);
      row.unread = 12;
      row.lastText = 'Updated';
      mesh.active = true;
      mesh.changed();
      await flush(tester);
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expectCleanList();
      await tester.tap(find.byKey(const ValueKey(kBobId)));
      expect(opened, kBobId);
    },
  );

  testWidgets('pinned, filtered and archived rows never show badges', (
    tester,
  ) async {
    prepareList();
    final bob = sc.state.chats.firstWhere((c) => c.id == kBobId);
    final carol = sc.state.chats.firstWhere((c) => c.id == kCarolId);
    await showList(tester);
    carol.put('pinned', true);
    await flush(tester);
    expect(find.text(t('chatsPinned').toUpperCase()), findsOneWidget);
    expectCleanList();
    await tester.tap(find.byKey(const ValueKey('chats.search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), carol.name);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(kBobId)), findsNothing);
    expectCleanList();
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    bob.put('pinned', true);
    await flush(tester);
    expectCleanList();
    bob.put('archived', true);
    await flush(tester);
    expect(find.byKey(const ValueKey(kBobId)), findsNothing);
    await tester.tap(find.text(t('archivedChats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(kBobId)), findsOneWidget);
    expectCleanList();
  });

  testWidgets(
    'list stays clean on lock, conflict, requests and replacement of identity',
    (tester) async {
      prepareList();
      final state = sc.state;
      final bob = state.contact(kBobId)!;
      await showList(tester);
      state.lockedCall = true;
      await flush(tester);
      expectCleanList();
      state.lockedCall = false;
      bob.conflict = true;
      await flush(tester);
      expectCleanList();
      bob.conflict = false;
      bob.request = 'out';
      await flush(tester);
      expectCleanList();
      bob.request = null;
      bob.put('ik', state.contact(kCarolId)!.ik);
      await flush(tester);
      expectCleanList();
    },
  );

  testWidgets(
    'long list leaves room for unread counts and never mounts session checks',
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
      expectCleanList();
      expect(
        tester.getTopRight(find.text(first.name)).dx,
        lessThan(tester.getTopLeft(find.text('123')).dx),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -1800));
      await tester.pumpAndSettle();
      expectCleanList();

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
      expectCleanList();
      await tester.tap(find.byKey(const ValueKey('chats.search')));
      await tester.pumpAndSettle();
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
