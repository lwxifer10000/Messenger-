import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/components/composer_panel.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart' show buzzText;
import '../support/fixtures.dart';
import '../support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  testWidgets(
    'Buzz shakes inside a stable target matching the attachment button',
    (tester) async {
      final sc = scene('chat-messages');
      final key = GlobalKey();
      final id = sc.id!;
      final rows = sc.state.msgs(id)!;
      rows.add(
        Msg(
          sc.state.map({
            'id': 'buzz-test',
            'from': id,
            'chatId': id,
            'ts': sc.nowMs,
            'status': 'received',
            'buzz': true,
            'text': buzzText,
          }),
        ),
      );
      await pumpScreen(
        tester,
        ChatView(id: id, state: sc.state, live: false),
        theme: Brightness.dark,
        scene: sc,
        accent: '#42e0ff',
        settle: false,
        disableAnimations: false,
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      final buzz = find.byKey(const ValueKey('composer-buzz'));
      final plus = find.byKey(const ValueKey('composer-plus'));
      expect(buzz, findsOneWidget);
      expect(tester.getSize(buzz), tester.getSize(plus));
      Color? fill(Finder target) => tester
          .widgetList<Container>(
            find.descendant(of: target, matching: find.byType(Container)),
          )
          .map((w) => w.decoration)
          .whereType<BoxDecoration>()
          .singleWhere((d) => d.shape == BoxShape.circle)
          .color;
      expect(fill(buzz), equals(fill(plus)));
      final center = tester.getCenter(buzz);
      expect(center.dy, tester.getCenter(plus).dy);
      expect(center.dx, lessThan(tester.getCenter(plus).dx));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pump();
      final glyph = find.descendant(
        of: buzz,
        matching: find.byType(ComposerGlyph),
      );
      final circle = find.descendant(
        of: buzz,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      final bounds = tester.getRect(circle);
      final positions = <double>{};
      const frames = String.fromEnvironment('BUZZ_FRAMES');
      for (int i = 0; i < (frames.isEmpty ? 6 : 40); i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.getCenter(buzz), center);
        expect(tester.getRect(circle), bounds);
        expect(
          (tester.widget<Container>(circle).decoration as BoxDecoration)
              .boxShadow,
          isNull,
        );
        positions.add(tester.getCenter(glyph).dx);
        if (frames.isNotEmpty) {
          await tester.runAsync(() async {
            final image =
                await (key.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '$frames/buzz$i.png',
            ).writeAsBytes(data!.buffer.asUint8List());
            image.dispose();
          });
        }
      }
      expect(positions.length, greaterThan(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
