import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/core/direct_document.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/composer_panel.dart';
import 'package:ripplo/ui/components/shared_phone.dart';
import 'package:ripplo/ui/components/sim_tools.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'core_msgs_test.dart' show FakeMesh;
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  final plus = find.byKey(const ValueKey('composer-plus'));
  final send = find.byKey(const ValueKey('composer-send'));
  final commands = <MethodCall>[];
  final contacts = <String>[];
  var access = true;

  setUp(() {
    setLocale('ro');
    bridge.mesh = FakeMesh();
    api.core.internet = InternetRoutes(changed: () {});
    commands.clear();
    contacts.clear();
    access = true;
  });

  Future<void> start(
    WidgetTester tester, {
    Brightness theme = Brightness.dark,
    String draft = '',
    bool card = false,
    bool group = false,
  }) async {
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(documentChannel, (call) async {
      commands.add(call);
      if (call.method == 'recentMedia') {
        return {
          'access': access,
          'items': [
            {'id': 7, 'video': false},
            {'id': 15, 'video': true, 'duration': 74000},
          ],
        };
      }
      if (call.method == 'recentThumbnail') {
        final type = call.arguments['id'] == 7 ? 'youtube' : 'tiktok';
        return File('tool/fixtures/$type.png').readAsBytesSync();
      }
      if (call.method == 'requestMedia') return false;
      return null;
    });
    bridge.setMockMethodCallHandler(SimTools.channel, (call) async {
      contacts.add(call.method);
      if (call.method == 'pickCard') {
        return {'name': 'Ana Pop', 'number': '+40700000000'};
      }
      return true;
    });
    final sc = scene(group ? 'chat-group' : 'chat-empty');
    final id = sc.id!;
    final s = sc.state..devCrypto = false;
    if (!group) {
      s.contact(id)!.verification = 'qr';
      s.contact(id)!.cardAck = true;
    }
    s.chats.firstWhere((x) => x.id == id).name = 'Mara';
    s.neighbors.add(
      Neighbor(
        s.map({
          'node': 'test-peer',
          'medium': 'ble',
          'card': {'id': id},
        }),
      ),
    );
    final rows = [
      (false, 'Ajungem la lac înainte de apus?'),
      (true, 'Da, mai avem zece minute.'),
      (false, 'Îmi trimiți locul unde ne întâlnim?'),
      (true, 'Sigur, îți trimit locația.'),
      if (card) (false, '👤 Ana Pop\n☎ +40700000000'),
    ];
    s.messages[id] = s.list<Msg>([
      for (final (i, (out, text)) in rows.indexed)
        {
          'id': 'example-$i',
          'chatId': id,
          'from': out ? 'me' : id,
          'text': text,
          'ts': sc.nowMs - (rows.length - i) * 120000,
          'status': out ? 'delivered' : 'received',
          'total': 1,
          'delivered': out ? 1 : 0,
        },
    ]);
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, initialText: draft),
      theme: theme,
      scene: sc,
    );
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(plus);
    await tester.pumpAndSettle();
    for (final image in find.byType(Image).evaluate()) {
      await tester.runAsync(() async {
        await precacheImage((image.widget as Image).image, image);
      });
    }
    await tester.pumpAndSettle();
  }

  test('only an exact card with a dialable number can be added', () {
    final card = SharedPhone.from('  Mara\nPop  ', '+40 700 000 000')!;
    expect(card.name, 'Mara Pop');
    expect(SharedPhone.parse(card.message)?.number, '+40700000000');
    for (final value in [
      '${card.message}\nother',
      '👤 Ana\n☎ *123#',
      '👤 Ana\n☎ tel:123',
      '👤 Ana\n☎ 123;456',
    ]) {
      expect(SharedPhone.parse(value), isNull);
    }
  });

  for (final theme in Brightness.values) {
    testWidgets('inline strip and four actions ${theme.name}', (tester) async {
      await start(tester, theme: theme);
      expect(commands, isEmpty);
      expect(find.text('Mesaj Messenger'), findsOneWidget);
      await expectGolden(tester, 'messenger', 'compose70', theme);
      await open(tester);
      for (final title in ['Galerie', 'Fișier', 'Contact', 'Locație']) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('Sondaj'), findsNothing);
      expect(find.text('1:14'), findsOneWidget);
      expect(find.byType(ComposerPanel), findsOneWidget);
      expect(commands.where((x) => x.method == 'requestMedia'), isEmpty);
      expect(
        tester.getBottomLeft(plus).dy,
        lessThan(tester.getTopLeft(find.byType(ComposerPanel)).dy),
      );
      await expectGolden(tester, 'messenger', 'panel70', theme);
      await tester.tap(find.text('1:14'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);
      expect(commands.last.method, 'pickGallery');
      expect(commands.last.arguments['recent'], 15);
      expect(commands.last.arguments['videos'], isTrue);
    });
  }

  testWidgets(
    'draft survives contact preview, cancellation and send control changes',
    (tester) async {
      await start(tester, draft: 'Salut!');
      expect(send, findsOneWidget);
      await open(tester);
      await tester.tap(find.text(t('sharePerson')));
      await tester.pumpAndSettle();
      expect(contacts, ['pickCard']);
      expect(find.text('Ana Pop'), findsOneWidget);
      expect(find.text('+40700000000'), findsOneWidget);
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Salut!'), findsOneWidget);
      expect(contacts, ['pickCard']);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(send, findsNothing);
      expect(plus, findsOneWidget);
    },
  );

  testWidgets('received contact only opens insert editor on explicit tap', (
    tester,
  ) async {
    await start(tester, card: true);
    expect(contacts, isEmpty);
    await tester.tap(find.text(t('smsAddContact')));
    await tester.pumpAndSettle();
    expect(contacts, ['saveCard']);
  });

  testWidgets('camera tap takes a photo and hold opens video capture', (
    tester,
  ) async {
    await start(tester);
    final camera = find.byWidgetPredicate(
      (w) => w is ComposerButton && w.icon == ComposerIcon.camera,
    );
    await tester.tap(camera);
    await tester.pumpAndSettle();
    await tester.longPress(camera);
    await tester.pumpAndSettle();
    expect(
      commands
          .where((c) => c.method == 'pickGallery')
          .map((c) => c.arguments['camera']),
      [true, true],
    );
    expect(commands.map((c) => c.arguments['videos']), [false, true]);
  });

  testWidgets(
    'storage access is optional and cannot block the Android picker',
    (tester) async {
      access = false;
      await start(tester);
      await open(tester);
      expect(commands.map((c) => c.method), ['recentMedia']);
      await tester.tap(find.text(t('attach')));
      await tester.pumpAndSettle();
      expect(commands.last.method, 'pickGallery');
      expect(commands.last.arguments['recent'], isNull);
      expect(commands.last.arguments['camera'], isNull);
    },
  );

  testWidgets('group files open the system picker and preserve the draft', (
    tester,
  ) async {
    await start(tester, group: true, draft: 'Salut!');
    await open(tester);
    await tester.tap(find.text(t('documentPick')));
    await tester.pumpAndSettle();
    expect(commands.last.method, 'pick');
    expect(find.text('Salut!'), findsOneWidget);
    expect(find.byType(ComposerPanel), findsNothing);
  });

  testWidgets('short landscape keeps actions reachable with a pending file', (
    tester,
  ) async {
    await start(tester);
    final state = tester.state<ChatViewState>(find.byType(ChatView));
    state.stageMedia([
      StagedMedia(
        name: 'note.txt',
        bytes: Uint8List(20),
        kind: 'file',
        type: 'text/plain',
      ),
    ]);
    tester.view.physicalSize = const Size(680, 310) * 2;
    await tester.pumpAndSettle();
    await open(tester);
    expect(find.text(t('location')), findsOneWidget);
    expect(send, findsNothing);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(send, findsOneWidget);
    expect(state.staged.single.name, 'note.txt');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'portrait, landscape and tablet layouts keep the bottom row accessible',
    (tester) async {
      await start(tester);
      await open(tester);
      for (final size in [
        const Size(320, 580),
        const Size(760, 360),
        const Size(960, 720),
      ]) {
        tester.view.physicalSize = size * 2;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getBottomRight(find.text(t('location'))).dy,
          lessThan(size.height),
        );
      }
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);
    },
  );
}
