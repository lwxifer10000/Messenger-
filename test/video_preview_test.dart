import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_video.dart';
import 'package:ripplo/ui/components/video_preview.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

const _channel = MethodChannel('messenger/videoPreview');

Att clip(int id) => Att(
  RipploState().map({
    'kind': 'video',
    'mime': 'video/mp4',
    'attId': 'same-id',
    'bytes': Uint8List.fromList([id]),
    'size': 1,
  }),
);

void main() {
  setUpAll(setUpGoldens);
  setUp(() => locale.value = 'ro');
  test('duration is compact and includes hours when needed', () {
    expect(videoTime(5), '0:05');
    expect(videoTime(90), '1:30');
    expect(videoTime(3671), '1:01:11');
  });

  testWidgets(
    'only visible clips load, and the same preview is reused on return',
    (tester) async {
      final calls = <int>[];
      final frame = fixturePng(40, 20);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
        call,
      ) async {
        calls.add((call.arguments as Uint8List).single);
        return {'frame': frame, 'durationMs': calls.last * 1000};
      });
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final items = [clip(1), clip(2), clip(3)];
      await pumpScreen(
        tester,
        SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              for (final item in items)
                SizedBox(height: kScreenSize.height, child: VideoPreview(item)),
            ],
          ),
        ),
        theme: Brightness.dark,
      );
      expect(calls, [1]);
      expect(find.text('0:01'), findsOneWidget);
      for (final offset in [kScreenSize.height, 0.0]) {
        scroll.jumpTo(offset);
        await tester.pump();
        await tester.pump();
      }
      expect(calls, [1, 2]);
      expect(find.text('0:01'), findsOneWidget);
    },
  );

  testWidgets('one decode at a time and pending work expires on close', (
    tester,
  ) async {
    final calls = <int>[];
    final pending = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add((call.arguments as Uint8List).single);
      return pending.future;
    });
    await pumpScreen(
      tester,
      Column(
        children: [
          for (final id in [1, 2, 3])
            SizedBox(height: 100, child: VideoPreview(clip(id))),
        ],
      ),
      theme: Brightness.dark,
    );
    expect(calls, [1]);
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(null);
    await tester.pump();
    expect(calls, [1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unsupported clip still opens and does not block the next preview',
    (tester) async {
      var taps = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
        call,
      ) async {
        if ((call.arguments as Uint8List).single == 1) {
          throw PlatformException(code: 'codec');
        }
        return {'frame': fixturePng(30, 20), 'durationMs': 65000};
      });
      await pumpScreen(
        tester,
        Column(
          children: [
            for (final id in [1, 2])
              VideoBubble(attachment: clip(id), onTap: () => taps++),
          ],
        ),
        theme: Brightness.light,
      );
      expect(find.text('1:05'), findsOneWidget);
      await tester.tap(find.byType(VideoBubble).first);
      expect(taps, 1);
    },
  );

  testWidgets('sent and received video previews in Romanian', (tester) async {
    final sc = scene('chat-empty');
    final id = sc.id!;
    final s = sc.state;
    s.devCrypto = false;
    s.neighbors = [
      {
        'card': {'id': id},
        'medium': 'l2cap',
      },
    ];
    s.contact(id)!.verification = 'qr';
    s.chats.firstWhere((x) => x.id == id).name = 'Mara';
    s.messages[id] = s.list<Msg>([
      for (final i in [1, 2])
        {
          'id': 'clip$i',
          'from': i == 2 ? 'me' : id,
          'ts': sc.nowMs - (3 - i) * 60000,
          'chatId': id,
          'status': i == 2 ? 'delivered' : 'received',
          if (i == 2) ...{'total': 1, 'delivered': 1},
          'att': {
            'kind': 'video',
            'mime': 'video/mp4',
            'size': 1,
            'bytes': Uint8List.fromList([i]),
          },
        },
    ]);
    final frame = fixturePng(320, 180);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      expect(call.method, 'extract');
      return {
        'frame': frame,
        'durationMs': (call.arguments as Uint8List).single == 1 ? 12000 : 78000,
      };
    });
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.text('0:12'), findsOneWidget);
    expect(find.text('1:18'), findsOneWidget);
    expect(find.byType(ChatVideoViewer), findsNothing);
    await tester.runAsync(() async {
      await precacheImage(
        MemoryImage(frame),
        tester.element(find.byType(VideoBubble).first),
      );
    });
    await tester.pump();
    await expectGolden(tester, 'messenger', 'video-preview', Brightness.dark);
  });
  testWidgets('a stalled preview releases the queue and ignores late replies', (
    tester,
  ) async {
    final calls = <int>[];
    final late = Completer<Object?>();
    final frame = fixturePng(40, 20);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add((call.arguments as Uint8List).single);
      if (calls.length == 1) return late.future;
      return {'frame': frame, 'durationMs': 7000};
    });
    await pumpScreen(
      tester,
      Column(
        children: [
          for (final id in [1, 2])
            SizedBox(height: 100, child: VideoPreview(clip(id))),
        ],
      ),
      theme: Brightness.light,
    );
    expect(calls, [1]);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    final before = calls.toList();
    late.complete({'frame': frame, 'durationMs': 13000});
    await tester.pump();
    await tester.pump();
    expect(before, [1, 2]);
    expect(find.text('0:07'), findsOneWidget);
    expect(find.text('0:13'), findsNothing);
  });

  testWidgets(
    'a transient preview failure can recover when the clip reappears',
    (tester) async {
      final item = clip(3);
      int calls = 0;
      final frame = fixturePng(40, 20);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
        call,
      ) async {
        if (++calls == 1) throw PlatformException(code: 'unavailable');
        return {'frame': frame, 'durationMs': 11000};
      });
      await pumpScreen(tester, VideoPreview(item), theme: Brightness.dark);
      expect(find.text('0:11'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpScreen(tester, VideoPreview(item), theme: Brightness.dark);
      expect(calls, 2);
      expect(find.text('0:11'), findsOneWidget);
    },
  );
}
