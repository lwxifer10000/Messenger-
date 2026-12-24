import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'package:ripplo/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/portraits.dart';
import 'package:ripplo/ui/components/scene_background.dart';
import 'package:ripplo/ui/avatar_widget.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/util/byte_encoding.dart';
import 'package:ripplo/util/avatar_image_processing.dart';
import 'package:ripplo/data/theme_language_prefs.dart';
import 'support/pump_screen.dart';
import 'support/fixtures.dart' show fixturePng;
import 'core_msgs_test.dart' hide main;

void main() {
  setUpAll(setUpGoldens);
  testWidgets('resize without scroll', (tester) async {
    final h = ValueNotifier<double>(200);
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ValueListenableBuilder<double>(
            valueListenable: h,
            builder: (context, height, child) => SizedBox(
              width: 80,
              height: height,
              child: SceneViewport(child: child!),
            ),
            child: const SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(height: 110),
                  SizedBox(
                    width: 80,
                    height: 80,
                    child: SceneBackground(BackdropArt.orbit, vivid: true),
                  ),
                  SizedBox(height: 320),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.hasRunningAnimations, isTrue);
    h.value = 80;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.hasRunningAnimations, isFalse);
    h.value = 200;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.hasRunningAnimations, isTrue);
  });

  testWidgets('regression 137 offscreen preview', (tester) async {
    final sc = ScrollController();
    addTearDown(sc.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 80,
            height: 80,
            child: SingleChildScrollView(
              controller: sc,
              child: const Column(
                children: [
                  SizedBox(
                    width: 80,
                    height: 80,
                    child: SceneBackground(BackdropArt.orbit, vivid: true),
                  ),
                  SizedBox(height: 320),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.hasRunningAnimations, isTrue);
    sc.jumpTo(300);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.hasRunningAnimations, isFalse);
    sc.jumpTo(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.hasRunningAnimations, isTrue);
  });

  testWidgets('gallery animates only portraits inside the scroll viewport', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 80,
            height: 80,
            child: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  for (final id in [80, 81, 82])
                    CharacterAvatar(id, size: 80, gallery: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    List<double> phases() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<Portrait>()
        .map((p) => p.phase)
        .toList();
    Future<void> advance() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await advance();
    expect(phases(), [greaterThan(0), 0, 0]);
    scroll.jumpTo(120);
    await advance();
    expect(phases(), [0, greaterThan(0), greaterThan(0)]);
    scroll.jumpTo(160);
    await advance();
    expect(phases(), [0, 0, greaterThan(0)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('avatar pixels animate without rebuilding the paint widget', (
    tester,
  ) async {
    for (final size in [40.0, 250.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: CharacterAvatar(80, size: size, loop: true)),
        ),
      );
      final art = find.byType(CharacterAvatar);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(of: art, matching: find.byType(RepaintBoundary)),
      );
      final paint = find.descendant(
        of: art,
        matching: find.byType(CustomPaint),
      );
      Future<List<int>?> pixels() => tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          return (await image.toByteData())!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      });
      await tester.pump(const Duration(milliseconds: 500));
      final widget = tester.widget<CustomPaint>(paint);
      final before = await pixels();
      expect(before, hasLength((size * size * 4).toInt()));
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.widget<CustomPaint>(paint), same(widget));
      final after = await pixels();
      expect(after, isNotNull);
      expect(after, isNot(equals(before)));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'gallery does not select a character for photos, legacy portraits or corrupt data',
    (tester) async {
      final legacy = await tester.runAsync(() => const Portrait(1).avatar());
      final photo = await tester.runAsync(
        () => makeAvatar(fixturePng(160, 160)),
      );
      expect(legacy, isNotNull);
      expect(photo, isNotNull);
      for (final value in [null, '', '!invalid', legacy, photo]) {
        expect(Portrait.selectedStudioId(value), isNull);
      }
    },
  );
  final studioIds = [
    for (var i = 0; i < Portrait.studio.length * Portrait.castSize; i++)
      Portrait.studioStart + i,
  ];
  test('studio identifies only assigned characters', () {
    for (final entry in Portrait.studio) {
      expect(entry.$2, hasLength(Portrait.castSize));
    }
    expect(Portrait.isStudio(studioIds.first - 1), isFalse);
    expect(Portrait.isStudio(studioIds.last + 1), isFalse);
  });
  for (final id in [64, ...studioIds]) {
    testWidgets(
      'artwork $id loops in the list and at zoom and respects reduced motion',
      (tester) async {
        final art = await tester.runAsync(() => Portrait(id).avatar());
        expect(Portrait.character(unb64(art!)), id);
        expect(Portrait.selectedStudioId(art), id == 64 ? null : id);
        await pumpScreen(
          tester,
          Center(
            child: ProfilePicture(name: 'Team', photo: art, size: 40),
          ),
          theme: Brightness.dark,
        );
        double phase() => tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.painter)
            .whereType<Portrait>()
            .last
            .phase;
        expect(phase(), 0);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: false);
        Future<void> checkMotion() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(seconds: 4));
          final before = phase();
          await tester.pump(const Duration(milliseconds: 400));
          expect(phase(), isNot(before));
        }

        await checkMotion();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(phase(), 0);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await checkMotion();
        await tester.tap(find.byType(ProfilePicture));
        await checkMotion();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        await tester.pumpAndSettle();
        expect(phase(), 0);
      },
    );
  }
  testWidgets(
    'group picture entry opens all emblems, supports removal and respects ownership',
    (tester) async {
      final a = await user('Tess');
      final g = a.core.ensureChat('team123', 'group', 'Team', [])
        ..['owner'] = a.id;
      final editor = TextEditingController();
      final photo = await tester.runAsync(() => const Portrait(65).avatar());
      g['groupPhoto'] = photo;
      Future<void> show() => pumpScreen(
        tester,
        GroupOptions(
          g,
          a.state,
          editor,
          () {},
          core: a.core,
          onSearch: () {},
          onShared: () {},
          onToggle: (_) {},
          onAlerts: (_) {},
        ),
        theme: Brightness.dark,
      );
      await show();
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('groupPicture')));
      await tester.pumpAndSettle();
      expect(
        find.byType(CharacterAvatar),
        findsNWidgets(Portrait.groupCount + 1),
      );
      await expectGolden(tester, 'messenger', 'group-picture', Brightness.dark);
      await tester.tap(find.text(t('removePhoto')));
      await tester.pumpAndSettle();
      expect(g.groupPhoto, isNull);
      g['owner'] = 'someoneElse';
      await show();
      await tester.pumpAndSettle();
      expect(find.text(t('groupPicture')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      editor.dispose();
      await a.core.close();
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'all group emblems have a bounded JPEG and current animation ID',
    (tester) async {
      await tester.runAsync(() async {
        for (
          var i = Portrait.groupStart;
          i < Portrait.groupStart + Portrait.groupCount;
          i++
        ) {
          final photo = await Portrait(i).avatar();
          expect(validGroupPhoto(photo), isTrue);
          expect(Portrait.character(unb64(photo)), i);
        }
        final old = unb64(await const Portrait(3).avatar())..[11] = 1;
        expect(Portrait.character(old), isNull);
        old[11] = 2;
        expect(Portrait.character(old), isNull);
        expect(Portrait.groupsRo.toSet(), hasLength(Portrait.groupCount));
      });
    },
  );
  testWidgets(
    'profile opens animated artwork and a normal photo at full size',
    (tester) async {
      final art = await tester.runAsync(() => const Portrait(1).avatar());
      final still = await tester.runAsync(
        () => makeGroupAvatar(fixturePng(146, 168)),
      );
      for (final image in [art!, still!]) {
        await pumpScreen(
          tester,
          Center(
            child: ProfilePicture(name: 'Ana', photo: image, size: 80),
          ),
          theme: Brightness.dark,
        );
        await tester.tap(find.byType(ProfilePicture));
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(InteractiveViewer),
            matching: find.byType(CharacterAvatar),
          ),
          image == art ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.byType(IconButton).last);
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsNothing);
      }
    },
  );
  testWidgets('each theme scene paints and survives reload', (tester) async {
    for (final item in BackdropArt.values) {
      final th = await ThemeController.load(Prefs(theme: {'art': item.name}));
      expect(th.colors.art, item);
      await tester.pumpWidget(MaterialApp(home: SceneBackground(item)));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(tester.hasRunningAnimations, item.animated);
      th.dispose();
    }
  });
  testWidgets('profile animation keeps moving and stops for reduced motion', (
    tester,
  ) async {
    Widget view(bool reduce) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: const Center(child: CharacterAvatar(64, size: 250)),
      ),
    );
    await tester.pumpWidget(view(false));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 4));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(view(true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
  test(
    'only owner can set, replace and clear the shared photo across three peers',
    () async {
      nodes.clear();
      final users = [await user('Ari'), await user('Bob'), await user('Dana')];
      final [a, b, c] = users;
      for (final u in users) {
        addTearDown(u.core.close);
      }
      for (int i = 0; i < 3; i++) {
        for (final v in users.skip(i + 1)) {
          final u = users[i];
          connect(u.mesh, v.mesh);
          await u.core.addContactFromLink(v.link);
          await unlock(u, v);
        }
      }
      final g = await a.core.createGroup('Team', [b.id, c.id]);
      await waitFor(() => users.every((u) => u.core.chatOf(g.id) != null));
      final first = await makeGroupAvatar(fixturePng(170, 170));
      expect(
        await codeOf(b.core.moderate(g.id, 'groupPhoto', b.id, value: first)),
        'read_only',
      );
      expect(
        await codeOf(
          a.core.moderate(g.id, 'groupPhoto', a.id, value: 'broken'),
        ),
        'read_only',
      );
      var rev = 0;
      for (final photo in [
        first,
        await makeGroupAvatar(fixturePng(125, 110)),
        '',
      ]) {
        await a.core.moderate(g.id, 'groupPhoto', a.id, value: photo);
        rev++;
        await waitFor(
          () => users.every((u) => u.core.chatOf(g.id)?.revision == rev),
        );
        for (final u in users) {
          expect(u.core.chatOf(g.id)!.groupPhoto, photo.isEmpty ? null : photo);
        }
      }
      await a.core.moderate(g.id, 'role', b.id, value: 'moderator');
      await waitFor(() => c.core.chatOf(g.id)?.role(b.id) == 'moderator');
    },
  );

  test(
    'saved scene survives controller recreation and is cleared by a gradient',
    () async {
      SharedPreferences.setMockInitialValues({});
      final th = ThemeController();
      addTearDown(th.dispose);
      th.setArt(BackdropArt.sakura);
      await Future<void>.delayed(Duration.zero);
      final restored = await ThemeController.load();
      addTearDown(restored.dispose);
      expect(restored.colors.art, BackdropArt.sakura);
      restored.setGradient('#1e3a8a');
      await Future<void>.delayed(Duration.zero);
      final next = await ThemeController.load();
      addTearDown(next.dispose);
      expect(next.colors.art, isNull);
      expect(next.gradient, '#1e3a8a');
    },
  );
  testWidgets(
    'background pauses offstage and respects reduced motion on return',
    (tester) async {
      Widget view(bool active, bool reduce) => MaterialApp(
        home: TickerMode(
          enabled: active,
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: const SceneBackground(BackdropArt.aurora),
          ),
        ),
      );
      for (final (active, reduce) in [
        (true, false),
        (false, false),
        (true, true),
        (true, false),
      ]) {
        await tester.pumpWidget(view(active, reduce));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.hasRunningAnimations, active && !reduce);
      }
    },
  );
  test(
    'group photo follows late join, offline catch-up and re-admission',
    () async {
      nodes.clear();
      final users = [
        await user('Ada'),
        await user('Ben'),
        await user('Cora'),
        await user('Dani'),
      ];
      for (final u in users) {
        addTearDown(u.core.close);
      }
      for (int i = 0; i < users.length; i++) {
        final u = users[i];
        for (final v in users.skip(i + 1)) {
          connect(u.mesh, v.mesh);
          await u.core.addContactFromLink(v.link);
          await unlock(u, v);
        }
      }
      final [a, b, c, d] = users;
      final g = await a.core.createGroup('Friends', [b.id, c.id]);
      Future<void> sync(int revision, int count) => waitFor(
        () =>
            users
                .take(count)
                .every((u) => u.core.chatOf(g.id)?.revision == revision) &&
            (g['pendingMod'] as List? ?? []).isEmpty,
      );
      await sync(0, 3);
      final photo = await makeGroupAvatar(fixturePng(156, 152));
      await a.core.moderate(g.id, 'groupPhoto', a.id, value: photo);
      await sync(1, 3);
      await a.core.moderate(g.id, 'add', d.id);
      await sync(2, 4);
      final joined = d.core.chatOf(g.id)!;
      expect(joined.groupPhoto, photo);
      d.mesh.offline = true;
      final second = await makeGroupAvatar(fixturePng(72, 113));
      expect(second, isNot(photo));
      await a.core.moderate(g.id, 'groupPhoto', a.id, value: second);
      await waitFor(() => c.core.chatOf(g.id)?.groupPhoto == second);
      expect(joined.groupPhoto, photo);
      d.mesh.offline = false;
      a.core.resendFor(d.id);
      await sync(3, 4);
      expect(joined.groupPhoto, second);
      await a.core.moderate(g.id, 'remove', d.id);
      await sync(4, 4);
      expect(joined.excluded, isTrue);
      await a.core.moderate(g.id, 'groupPhoto', a.id, value: '');
      await sync(5, 3);
      expect(joined.revision, 4);
      await a.core.moderate(g.id, 'add', d.id);
      await sync(6, 4);
      expect(joined.excluded, isFalse);
      expect(joined.groupPhoto, isNull);
      final msg = await d.core.sendText(g.id, 'back');
      await waitFor(() => msg.status == 'delivered');
      expect(msg.delivered, 3);
    },
  );
}
