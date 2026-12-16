import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_media_viewer.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'services/sec_mesh.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(() async {
    bridge.mesh = SecMesh();
    await setUpGoldens();
  });
  setUp(() => locale.value = 'ro');
  Future<ChatViewState> open(WidgetTester tester, String kind) async {
    final sc = scene('chat-empty');
    final s = sc.state;
    final id = sc.id!;
    s.messages[id] = s.list<Msg>([
      for (final key in ['one', 'two'])
        {
          'id': key,
          'chatId': id,
          'from': id,
          'ts': sc.nowMs - 1000,
          'status': 'received',
          'att': {
            'kind': kind,
            'mime': kind == 'voice' ? 'audio/mp4' : 'image/png',
            'bytes': kind == 'voice' ? Uint8List(3) : fixturePng(20, 20),
            'duration': 5,
          },
        },
    ]);
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    return tester.state<ChatViewState>(find.byType(ChatView));
  }

  for (final action in ['stop', 'switch', 'close']) {
    testWidgets('a cancelled voice load cannot interrupt chat after $action', (
      tester,
    ) async {
      final state = await open(tester, 'voice');
      final pending = [Completer<String>(), Completer<String>()];
      int calls = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => pending[calls++].future,
      );
      final first = state.play(state.msgs.first);
      await tester.pump();
      expect(calls, 1);
      Future<void>? next;
      if (action == 'close') {
        await tester.pumpWidget(const SizedBox.shrink());
      } else {
        next = state.play(
          action == 'stop' ? state.msgs.first : state.msgs.last,
        );
        await tester.pump();
      }
      pending.first.completeError(PlatformException(code: 'late'));
      await tester.pump();
      await first;
      final toast = ui.toastText;
      final playing = state.playing;
      if (action == 'switch') {
        await state.stopAudio();
        pending.last.completeError(PlatformException(code: 'late'));
        await tester.pump();
      }
      await next;
      ui.reset();
      expect(toast, isEmpty);
      if (action == 'switch') expect(playing, 'two');
    });
  }

  testWidgets('stopping during a successful voice write deletes the file', (
    tester,
  ) async {
    final state = await open(tester, 'voice');
    final cache = Directory.systemTemp.createTempSync('messenger_voice_');
    addTearDown(() => cache.deleteSync(recursive: true));
    final pending = Completer<String>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => pending.future,
    );
    var done = false;
    unawaited(state.play(state.msgs.first).whenComplete(() => done = true));
    await tester.pump();
    expect(state.playing, 'one');
    await state.stopAudio();
    pending.complete(cache.path);
    for (var n = 0; n < 100 && !done; n++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(done, isTrue);
    expect(cache.listSync(recursive: true).whereType<File>(), isEmpty);
    expect(state.audio, isNull);
    expect(state.playing, isNull);
    expect(ui.toastText, isEmpty);
  });

  testWidgets('chat and fullscreen photos have an unavailable image fallback', (
    tester,
  ) async {
    final state = await open(tester, 'image');
    state.openMedia(state.msgs.first);
    await tester.pump();
    final images = tester
        .widgetList<Image>(find.byType(Image))
        .where(
          (image) => image.image is MemoryImage || image.image is ResizeImage,
        )
        .toList();
    expect(find.byType(ChatMediaViewer), findsOneWidget);
    expect(images.length, greaterThanOrEqualTo(3));
    for (final image in images) {
      expect(image.errorBuilder, isNotNull);
      final error = image.errorBuilder!(
        state.context,
        const FormatException(),
        null,
      );
      expect((error as Text).data, t('mediaMissing'));
    }
  });
}
