import 'package:ripplo/ui/components/call_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ripplo/translations.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart' show maxGroup;
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'package:ripplo/ui/components/location_sheet.dart';
import 'package:ripplo/ui/components/radar.dart';
import 'package:ripplo/ui/components/portraits.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/util/mesh_thumbnail.dart';

import 'package:material_ui/material_ui.dart';
import 'support/fixtures.dart';
import 'views/settings_view_golden_test.dart'
    show settingsScreen, openSettingsPanel;
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final group in [false, true]) {
    testWidgets(
      'call events in chat use history icons and type, group=$group',
      (tester) async {
        final sc = scene(group ? 'chat-group' : 'chat-messages');
        final id = sc.id!;
        sc.state.messages[id] = sc.state.list<Msg>([
          for (final video in [false, true])
            {
              'id': 'log-$video',
              'chatId': id,
              'from': 'system',
              'text': 'old label',
              'ts': sc.nowMs,
              'status': 'received',
              'callRecord': {
                'dir': 'out',
                'reason': video ? 'cancelled' : 'ended',
                'ms': video ? 0 : 14000,
                'video': video,
              },
            },
        ]);
        await pumpScreen(
          tester,
          ChatView(id: id, state: sc.state, live: false),
          theme: Brightness.dark,
          scene: sc,
        );
        expect(
          find.textContaining(t(group ? 'gcVideo' : 'videoCall')),
          findsOneWidget,
        );
        expect(find.textContaining(t('call_cancelled')), findsOneWidget);
        expect(
          find.textContaining(t(group ? 'gcVoice' : 'audioCall')),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Lucide &&
                w.icon == callDirection(missed: false, incoming: false),
          ),
          findsNWidgets(2),
        );
        expect(find.byType(CallGlyph), findsWidgets);
      },
    );
  }
  test('all members have consistent, distinct, readable name colors', () {
    final ids = List.generate(maxGroup, (i) => 'id-$i');
    for (final c in [
      RipploColors.resolve(light: true),
      RipploColors.resolve(light: false),
      RipploColors.resolve(
        light: false,
        amoled: true,
        accent: hexColor('#ea6a5f'),
      ),
    ]) {
      final colors = groupAuthorColors(ids, c);
      expect(colors, groupAuthorColors(ids.reversed, c));
      expect(colors.values.toSet(), hasLength(maxGroup));
      for (final color in colors.values) {
        for (final background in [c.surface2, c.surface]) {
          final fg = color.computeLuminance() + .05;
          final bg = background.computeLuminance() + .05;
          expect(fg > bg ? fg / bg : bg / fg, greaterThanOrEqualTo(4.5));
        }
      }
    }
  });
  test('M32 fixed budget, image recovery and corrupted input', () {
    final src = img.Image(width: 127, height: 76);
    for (final p in src) {
      p
        ..r = p.x * 2
        ..g = p.y * 3
        ..b = (p.y * p.x) % 256;
    }
    final text = encodeMeshThumbnail(img.encodePng(src));
    expect(text.length, 752);
    final decoded = img.decodePng(thumbnailPng(meshPixels(text)!))!;
    expect(decoded.width, 32);
    expect(decoded.height, 32);
    expect(meshPixels(text.substring(1)), isNull);
    expect(meshPixels('${text.substring(0, 751)}!'), isNull);
    expect(meshPixels('geo:0,1'), isNull);
  });
  test('east across dateline and north at equator', () {
    final d = direction(
      ChatPoint.checked(0, 179.999)!,
      ChatPoint.checked(0, -179.999)!,
    );
    expect(d.meters, closeTo(222.39, 0.1));
    expect(d.degrees, closeTo(90, 0.01));
    expect(
      direction(ChatPoint.checked(0, 0)!, ChatPoint.checked(1, 0)!).degrees,
      0,
    );
  });
  test('emoji insertion keeps the remainder and cursor', () {
    final editor = TextEditingController(text: 'aabb')
      ..selection = const TextSelection(baseOffset: 1, extentOffset: 3);
    insertChatText(editor, '😀');
    expect(editor.text, 'a😀b');
    expect(editor.selection.baseOffset, 3);
    editor.dispose();
  });
  testWidgets('group header opens roster and inserts mention', (tester) async {
    locale.value = 'ro';
    final sc = scene('chat-group');
    final chat = sc.state.chats.firstWhere((c) => c.id == sc.id);
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.text(chat.name).first);
    await tester.pumpAndSettle();
    expect(find.byType(GroupOptions), findsOneWidget);
    await expectGolden(tester, 'messenger', 'group', Brightness.dark);
    await tester.tap(find.text(t('mentionAll')));
    await tester.pumpAndSettle();
    expect(find.text('@all '), findsOneWidget);
  });
  testWidgets(
    'group menu labels every author, switches notifications and jumps to a link',
    (tester) async {
      locale.value = 'ro';
      final sc = scene('chat-group');
      final state = sc.state;
      final id = sc.id!;
      final chat = state.chats.firstWhere((c) => c.id == id);
      state.contact(kBobId)!.name = 'Mara';
      state.contact(kCarolId)!.name = 'Radu';
      state.messages[id] = state.list<Msg>([
        for (final (i, from) in [kBobId, kBobId, kCarolId, 'me'].indexed)
          {
            'id': 'item-$i',
            'from': from,
            'chatId': id,
            'ts': sc.nowMs + i * 1000,
            'text': i == 2 ? 'https://example.org/hike' : 'Test $i',
            'status': 'received',
          },
      ]);
      final key = GlobalKey<ChatViewState>();
      await pumpScreen(
        tester,
        ChatView(key: key, id: id, state: state, live: false),
        theme: Brightness.dark,
        scene: sc,
      );
      expect(find.text('Mara'), findsNWidgets(2));
      expect(find.text('Radu'), findsOneWidget);
      final labels = tester
          .widgetList<GroupAuthor>(find.byType(GroupAuthor))
          .toList();
      expect(labels[0].color, isNotNull);
      expect(labels[0].color, labels[1].color);
      expect(labels[0].color, isNot(labels[2].color));
      await tester.tap(
        find.byWidgetPredicate((w) => w is RIconBtn && w.icon == groupMenuIcon),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GroupOptions), findsOneWidget);
      await tester.tap(find.text(t('mentions')));
      await tester.pumpAndSettle();
      expect(chat['alerts'], 'mentions');
      await tester.tap(find.text(t('pinChat')));
      await tester.pumpAndSettle();
      expect(chat['pinned'], isTrue);
      await tester.tap(find.text(t('sharedItems')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Radu · '), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(RSheet),
          matching: find.text('example.org'),
        ),
      );
      await tester.pump();
      expect(key.currentState!.flashId, 'item-2');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(key.currentState!.tool, isNull);
    },
  );
  test('unknown and duplicate group authors have distinct labels', () {
    final sc = scene('chat-group');
    final group = sc.state.chats.firstWhere((c) => c.id == sc.id);
    sc.state.contact(kBobId)!.name = 'Maria';
    sc.state.contact(kCarolId)!.name = 'Maria';
    expect(
      groupMemberName(sc.state, group, kBobId),
      isNot(groupMemberName(sc.state, group, kCarolId)),
    );
    expect(
      groupMemberName(sc.state, group, 'OTHERID012345'),
      endsWith('012345'),
    );
  });
  testWidgets('announcement participants cannot post using the menu', (
    tester,
  ) async {
    final sc = scene('chat-group');
    final group = sc.state.chats.firstWhere((c) => c.id == sc.id);
    group['announcements'] = true;
    group['owner'] = kBobId;
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.light,
      scene: sc,
    );
    await tester.tap(find.text(group.name).first);
    await tester.pumpAndSettle();
    expect(find.text(t('mentionAll')), findsNothing);
    expect(find.text(t('sharedItems')), findsOneWidget);
    expect(find.text(t('creator')), findsOneWidget);
  });
  testWidgets('saved draft, search and local conversation options', (
    tester,
  ) async {
    locale.value = 'ro';
    final sc = scene('chat-messages');
    final chat = sc.state.chats.firstWhere((c) => c.id == sc.id);
    chat['draft'] = 'Rezervă';
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.light,
      scene: sc,
    );
    expect(find.text('Rezervă'), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RIconBtn && w.icon == LucideIcons.search,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('pinChat')));
    await tester.pumpAndSettle();
    expect(chat['pinned'], isTrue);
    await tester.tap(find.text(t('archiveChat')));
    await tester.pumpAndSettle();
    expect(chat['archived'], isTrue);
    await tester.enterText(find.byType(TextField).last, 'square');
    await tester.pumpAndSettle();
    expect(find.textContaining('REZULTATE · 1'), findsOneWidget);
  });
  testWidgets(
    'compact gallery previews without choosing and returns after pinch zoom',
    (tester) async {
      final sc = scene('settings-top');
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpScreen(
        tester,
        settingsScreen(sc, Brightness.dark, controller),
        theme: Brightness.dark,
        scene: sc,
      );
      tester.view.physicalSize = const Size(640, 1400);
      await tester.pumpAndSettle();
      await openSettingsPanel(tester, 'profile');
      await tester.tap(find.text(t('portraits')));
      await tester.pumpAndSettle();
      Finder avatar(int id) => find.byWidgetPredicate(
        (w) => w is CharacterAvatar && w.id == id && w.gallery,
      );
      final first = avatar(Portrait.studioStart);
      final fourth = avatar(Portrait.studioStart + 3);
      expect(tester.getCenter(first).dy, tester.getCenter(fourth).dy);
      expect(tester.getSize(first).width, greaterThanOrEqualTo(48));
      await tester.longPress(first);
      await tester.pumpAndSettle();
      final viewer = find.byType(InteractiveViewer);
      expect(viewer, findsOneWidget);
      final enlarged = find.descendant(
        of: viewer,
        matching: find.byType(CharacterAvatar),
      );
      expect(tester.widget<CharacterAvatar>(enlarged).id, Portrait.studioStart);
      final center = tester.getCenter(viewer);
      final left = await tester.startGesture(
        center - const Offset(25, 0),
        pointer: 1,
      );
      final right = await tester.startGesture(
        center + const Offset(25, 0),
        pointer: 2,
      );
      for (final offset in [20.0, 45.0]) {
        await left.moveTo(center - Offset(25 + offset, 0));
        await right.moveTo(center + Offset(25 + offset, 0));
        await tester.pump();
      }
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(
        tester
            .renderObject<RenderBox>(enlarged)
            .getTransformTo(null)
            .getMaxScaleOnAxis(),
        greaterThan(1),
      );
      await tester.tap(find.byType(IconButton).last);
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(first, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'selected avatar leads its collection and can be previewed without rewriting the profile',
    (tester) async {
      final previousLocale = locale.value;
      locale.value = 'en';
      addTearDown(() => locale.value = previousLocale);
      final sc = scene('settings-top');
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final photo = await tester.runAsync(() => const Portrait(139).avatar());
      sc.state.profile!.avatar = photo!;
      await pumpScreen(
        tester,
        settingsScreen(sc, Brightness.light, controller),
        theme: Brightness.light,
        scene: sc,
      );
      await openSettingsPanel(tester, 'profile');
      await tester.tap(find.text(t('portraits')));
      await tester.pumpAndSettle();
      final gallery = find.byWidgetPredicate(
        (w) => w is CharacterAvatar && w.gallery,
      );
      expect(
        tester.widgetList<CharacterAvatar>(gallery).map((w) => w.id).toSet(),
        hasLength(60),
      );
      expect(tester.widget<CharacterAvatar>(gallery.first).id, 139);
      final active = find
          .ancestor(of: gallery.first, matching: find.byType(Pressable))
          .first;
      expect(tester.widget<Pressable>(active).selected, isTrue);
      expect(tester.widget<Pressable>(active).label, contains('Sprout'));
      await expectGolden(
        tester,
        'messenger',
        'portraits-selected',
        Brightness.light,
      );
      await tester.longPress(gallery.first);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byType(IconButton).last);
      await tester.pumpAndSettle();
      await tester.tap(gallery.first);
      await tester.pumpAndSettle();
      expect(gallery, findsNothing);
      expect(sc.state.profile!.avatar, photo);
    },
  );
  testWidgets('Romanian portrait chooser', (tester) async {
    locale.value = 'ro';
    final sc = scene('settings-top');
    await pumpScreen(
      tester,
      settingsScreen(sc, Brightness.dark, ScrollController()),
      theme: Brightness.dark,
      scene: sc,
    );
    await openSettingsPanel(tester, 'profile');
    await tester.tap(find.text(t('portraits')));
    await tester.pumpAndSettle();
    expect(find.text(t('portraitHint')), findsOneWidget);
    final gallery = tester
        .widgetList<CharacterAvatar>(find.byType(CharacterAvatar))
        .where((a) => a.gallery)
        .map((a) => a.id)
        .toList();
    expect(gallery.toSet(), hasLength(60));
    expect(Portrait.studio, hasLength(5));
    for (final (category, entry) in Portrait.studio.indexed) {
      expect(find.text(t(entry.$1)), findsOneWidget);
      expect(entry.$2, hasLength(12));
      for (final id in gallery.skip(category * 12).take(12)) {
        expect(Portrait.studioCategory(id), category);
      }
    }
    expect(gallery, hasLength(60));
    await expectGolden(tester, 'messenger', 'portraits', Brightness.dark);
  });
  test('AMOLED background', () {
    expect(ThemeController(mode: 'amoled').colors.bg, const Color(0xff000000));
  });
  testWidgets(
    'opening chat radar starts local positioning and closing stops sensors',
    (tester) async {
      locale.value = 'ro';
      final sc = scene('chat-messages');
      final msg = sc.state.msgs(sc.id!)!.first;
      msg.text = 'geo:44,26';
      msg['ts'] = DateTime(2026, 1, 14, 15, 20).millisecondsSinceEpoch;
      msg.remove('att');
      const channel = MethodChannel('messenger/chat_location');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'current') return [44.001, 26, 8];
        if (call.method == 'startCompass') return true;
        return null;
      });
      await pumpScreen(
        tester,
        ChatRadar([msg], sc.state, msg.id, () {}),
        theme: Brightness.dark,
        scene: sc,
      );
      await tester.pump();
      expect(calls, ['current', 'startCompass']);
      expect(find.text(t('localFix')), findsNothing);
      expect(find.text(t('compass')), findsNothing);
      expect(find.text('111 m'), findsOneWidget);
      expect(find.textContaining('111 m · 180°'), findsOneWidget);
      expect(find.text(t('northFixed')), findsOneWidget);
      expect(find.byType(Avatar), findsNWidgets(2));
      await expectGolden(tester, 'messenger', 'radar', Brightness.dark);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(calls, ['current', 'startCompass', 'stopCompass']);
    },
  );
  testWidgets('48 legacy JPEGs remain compatible outside the picker', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final pictures = <String>{};
      for (var i = 0; i < Portrait.count; i++) {
        final picture = await Portrait(i).avatar();
        expect(isAvatar(picture), isTrue);
        pictures.add(picture);
      }
      expect(pictures.length, 48);
    });
  });
}
