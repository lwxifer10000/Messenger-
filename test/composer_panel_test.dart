import 'dart:io';
import 'package:ripplo/ui/components/media_album_grid.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/core/direct_document.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/composer_panel.dart';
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
  var access = true;

  setUp(() {
    setLocale('ro');
    bridge.mesh = FakeMesh();
    api.core.internet = InternetRoutes(changed: () {});
    commands.clear();
    access = true;
    api.state.settings['fullGallery'] = true;
  });

  Future<void> start(
    WidgetTester tester, {
    Brightness theme = Brightness.dark,
    String draft = '',
    bool card = false,
    bool group = false,
    bool album = false,
    bool emptyRecents = false,
    bool files = false,
  }) async {
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(documentChannel, (call) async {
      commands.add(call);
      if (files && call.method == 'pick') {
        return {
          'items': [
            for (final n in ['a', 'b'])
              {'name': '$n.pdf', 'inline': n, 'size': 1},
          ],
        };
      }
      if (files && call.method == 'readDocument') {
        return Uint8List.fromList([call.arguments['token'] == 'a' ? 1 : 2]);
      }
      if (call.method == 'recentMedia') {
        return {
          'access': access,
          'items': emptyRecents
              ? []
              : [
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
    if (album) {
      final bytes = fixturePng(36, 24);
      final sender = group
          ? s.chats.firstWhere((e) => e.id == id).members!.first
          : id;
      s.messages[id] = s.list<Msg>([
        for (var i = 0; i < 7; i++)
          {
            'id': 'picture-$i',
            'chatId': id,
            'from': sender,
            'ts': sc.nowMs + i,
            'status': 'received',
            'album': '${"b" * 32}:$i',
            'att': {
              'kind': 'image',
              'mime': 'image/png',
              'bytes': bytes,
              'size': bytes.length,
            },
            if (i == 6) 'text': 'Weekend',
          },
      ]);
    }
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, initialText: draft),
      theme: theme,
      scene: sc,
    );
  }

  for (final group in [false, true]) {
    testWidgets('received album expands in chat group=$group', (tester) async {
      await start(tester, group: group, album: true);
      expect(find.byType(MediaAlbumGrid), findsOneWidget);
      expect(find.text('Weekend'), findsOneWidget);
      await tester.tap(find.text('+2'));
      await tester.pumpAndSettle();
      expect(find.text('+2'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MediaAlbumGrid),
          matching: find.byType(Image),
        ),
        findsNWidgets(7),
      );
      expect(tester.takeException(), isNull);
    });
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

  testWidgets('private gallery does not enumerate device thumbnails', (
    tester,
  ) async {
    api.state.settings['fullGallery'] = false;
    await start(tester);
    await open(tester);
    expect(
      commands.where(
        (c) => [
          'recentMedia',
          'recentThumbnail',
          'requestMedia',
        ].contains(c.method),
      ),
      isEmpty,
    );
    expect(find.text(t('galleryVideo')), findsOneWidget);
    expect(find.text(t('meshPhoto')), findsOneWidget);
    expect(find.text(t('showRecent')), findsNothing);
    expect(find.text('Galerie'), findsOneWidget);
  });

  testWidgets('empty Android media list shows shortcuts with access granted', (
    tester,
  ) async {
    await start(tester, emptyRecents: true);
    await open(tester);
    expect(commands.map((c) => c.method), ['recentMedia']);
    expect(find.text(t('galleryVideo')), findsOneWidget);
    expect(find.text(t('meshPhoto')), findsOneWidget);
    expect(find.text(t('showRecent')), findsNothing);
    expect(find.text('Galerie'), findsOneWidget);
  });

  for (final theme in Brightness.values) {
    testWidgets('inline strip and three actions ${theme.name}', (tester) async {
      await start(tester, theme: theme);
      expect(commands, isEmpty);
      expect(find.text('Mesaj Messenger'), findsOneWidget);
      await expectGolden(tester, 'messenger', 'compose70', theme);
      await open(tester);
      for (final title in ['Galerie', 'Fișier', 'Locație']) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('Sondaj'), findsNothing);
      expect(find.text('Contact'), findsNothing);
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

  for (final group in [false, true]) {
    testWidgets(
      'recent mixed selection can toggle and confirm in order group=$group',
      (tester) async {
        await start(tester, group: group);
        await open(tester);
        await tester.longPress(find.text('1:14'));
        await tester.pumpAndSettle();
        expect(find.text('Gata (1)'), findsOneWidget);
        final photo = find.bySemanticsLabel(t('recentPhoto')).first;
        await tester.tap(photo);
        await tester.pumpAndSettle();
        await tester.tap(find.text('1:14'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('1:14'));
        await tester.pumpAndSettle();
        expect(commands.where((c) => c.method == 'pickGallery'), isEmpty);
        await tester.tap(find.text('Gata (2)'));
        await tester.pumpAndSettle();
        expect(commands.last.arguments['recents'], [
          {'id': 7, 'video': false},
          {'id': 15, 'video': true},
        ]);
      },
    );
    testWidgets('select files, read one at a time and remove group=$group', (
      tester,
    ) async {
      await start(tester, group: group, files: true);
      await open(tester);
      await tester.tap(find.text(t('documentPick')));
      await tester.pumpAndSettle();
      expect(commands.last.arguments['limit'], 10);
      final state = tester.state<ChatViewState>(find.byType(ChatView));
      expect(state.staged.map((e) => e.name), ['a.pdf', 'b.pdf']);
      expect(await state.staged.last.read(), [2]);
      await tester.tap(find.bySemanticsLabel(t('cancel')).first);
      await tester.pumpAndSettle();
      expect(state.staged.single.name, 'b.pdf');
      expect(commands.last.method, 'releaseDocument');
    });
  }
  testWidgets('cancel multi-select leaves the draft and no selection', (
    tester,
  ) async {
    await start(tester, draft: 'Salut!');
    await open(tester);
    await tester.longPress(find.text('1:14'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();
    expect(commands.where((c) => c.method == 'pickGallery'), isEmpty);
    expect(find.text('Salut!'), findsOneWidget);
    expect(find.text(t('documentPick')), findsOneWidget);
    await tester.tap(find.text('1:14'));
    await tester.pumpAndSettle();
    expect(commands.last.arguments['recent'], 15);
    expect(commands.last.arguments['recents'], isNull);
  });
  testWidgets(
    'close chat releases all pending document handles without reading',
    (tester) async {
      await start(tester, group: true, files: true);
      await open(tester);
      await tester.tap(find.text(t('documentPick')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(commands.where((c) => c.method == 'readDocument'), isEmpty);
      expect(
        commands
            .where((c) => c.method == 'releaseDocument')
            .map((c) => c.arguments['token']),
        ['a', 'b'],
      );
    },
  );
  testWidgets('draft survives opening and closing the panel', (tester) async {
    await start(tester, draft: 'Salut!');
    expect(send, findsOneWidget);
    await open(tester);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.text('Salut!'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(send, findsNothing);
    expect(plus, findsOneWidget);
  });

  testWidgets(
    'old phone cards remain readable as text without an address-book action',
    (tester) async {
      await start(tester, card: true);
      expect(find.text('Adaugă în agendă'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'\+40700000000')), findsWidgets);
    },
  );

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
      expect(find.text(t('showRecent')), findsOneWidget);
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
    final remove = find.bySemanticsLabel(t('cancel')).first;
    expect(tester.getSize(remove).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(state.staged, isEmpty);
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
