import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ripplo/translations.dart';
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
import 'views/settings_view_golden_test.dart' show settingsScreen;
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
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
  test('SIM rejects service strings and unrelated URI schemes', () {
    expect(normalizePhone('+40 (722) 123-456'), '+40722123456');
    for (final s in ['*123#', 'sms:123', '123?body=test', '123,123', '123\n']) {
      expect(normalizePhone(s), isNull);
    }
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
  testWidgets('Romanian portrait chooser', (tester) async {
    locale.value = 'ro';
    final sc = scene('settings-top');
    await pumpScreen(
      tester,
      settingsScreen(sc, Brightness.dark, ScrollController()),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.text(t('portraits')));
    await tester.pumpAndSettle();
    expect(find.text(t('portraitHint')), findsOneWidget);
    await expectGolden(tester, 'messenger', 'portraits', Brightness.dark);
  });
  test('AMOLED background', () {
    expect(ThemeController(mode: 'amoled').colors.bg, const Color(0xff000000));
  });
  testWidgets('radar only requests location on tap and stops sensor on close', (
    tester,
  ) async {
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
    expect(calls, isEmpty);
    await tester.tap(find.text(t('localFix')));
    await tester.pumpAndSettle();
    expect(find.text('111 m'), findsOneWidget);
    expect(find.text(t('northFixed')), findsOneWidget);
    await expectGolden(tester, 'messenger', 'compass', Brightness.dark);
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.byType(Avatar), findsNWidgets(2));
    await expectGolden(tester, 'messenger', 'radar', Brightness.dark);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(calls, ['current', 'startCompass', 'stopCompass']);
  });
  testWidgets('48 different compatible portraits', (tester) async {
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
