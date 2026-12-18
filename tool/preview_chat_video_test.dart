// Run with flutter test tool/preview_chat_video_test.dart.
// Real ChatView, with deterministic artwork instead of contacting providers.
import 'dart:io';
import 'preview_output.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/services/chat_links.dart';
import 'package:ripplo/translations.dart' show setLocale;
import 'package:ripplo/ui/views/conversation_view.dart';
import '../test/support/pump_screen.dart';
import '../test/support/fixtures.dart';

void main() {
  setUpAll(setUpGoldens);
  testWidgets('received video links load both posters without a tap', (
    tester,
  ) async {
    setLocale('ro');
    final sc = scene('chat-messages');
    final s = sc.state
      ..devCrypto = false
      ..insecureStorage = false;
    // ChatView uses the scene, while the link reader rechecks live consent.
    // Exercise both privacy states with a local, deterministic loader.
    final previous = api.state.settings['askVideo'];
    addTearDown(() {
      if (previous == null) {
        api.state.settings.remove('askVideo');
      } else {
        api.state.settings['askVideo'] = previous;
      }
    });
    s.settings['autoVideoPreview'] = true;
    api.state.settings['askVideo'] = true;
    s.settings['askVideo'] = true;
    final id = sc.id!;
    final loads = <String>[];
    final pool = VideoPreviewPool((link) async {
      final provider = link.provider!;
      loads.add(provider);
      final cover = File('tool/fixtures/$provider.png').readAsBytesSync();
      final title = provider == 'youtube'
          ? 'Apus peste lac'
          : 'Sub lumina lunii';
      return ((title: title, description: 'Peisaje', image: null), cover);
    });
    final messages = [
      'https://youtu.be/jNQXAC9IVRw',
      'https://vm.tiktok.com/ZMfoo32/',
    ];
    s.messages[id] = s.list<Msg>([
      for (final (i, text) in messages.indexed)
        {
          'id': 'clip$i',
          'from': id,
          'chatId': id,
          'ts': sc.nowMs - (2 - i) * 60000,
          'text': text,
          'status': 'received',
        },
    ]);
    final key = GlobalKey();
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, videoPreviews: pool),
      theme: Brightness.dark,
      scene: sc,
      wrap: (child) => RepaintBoundary(key: key, child: child),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(loads, isEmpty, reason: 'Consent must override automatic previews');
    s.settings['askVideo'] = false;
    api.state.settings['askVideo'] = false;
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false, videoPreviews: pool),
      theme: Brightness.dark,
      scene: sc,
      wrap: (child) => RepaintBoundary(key: key, child: child),
    );
    await tester.pump(const Duration(milliseconds: 330));
    for (var n = 0; n < 5; n++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 85)),
      );
      await tester.pump(const Duration(milliseconds: 90));
    }
    await tester.pumpAndSettle();
    expect(loads, unorderedEquals(['youtube', 'tiktok']));
    expect(find.text('Apus peste lac'), findsOneWidget);
    expect(find.text('Sub lumina lunii'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final view =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await view.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      previewOutput(
        'chat-video-0.66.68.png',
      ).writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
