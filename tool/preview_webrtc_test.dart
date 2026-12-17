// Regenerate with flutter test tool/preview_webrtc_test.dart.
// Real Flutter call overlay with two simulated video frames and FPS samples.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/translations.dart' show setLocale;
import 'package:ripplo/ui/components/call_overlay.dart';
import 'package:ripplo/ui/components/portraits.dart';
import '../test/support/pump_screen.dart';

Future<Uint8List> picture(int n) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(0, 720)
    ..rotate(-1.57079632679);
  final primary = Color(Portrait.palette[n % 8]);
  const area = Rect.fromLTWH(0, 0, 720, 1280);
  canvas.drawRect(
    area,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(720, 1280), [
        primary,
        const Color(0xff141e33),
      ]),
  );
  for (final (center, radius) in [
    (const Offset(35, 430), 220.0),
    (const Offset(636, 897), 330.0),
  ]) {
    canvas.drawCircle(center, radius, Paint()..color = const Color(0x12ffffff));
  }
  canvas.translate(106, 360);
  Portrait(n).paint(canvas, const Size(508, 508));
  final pic = recorder.endRecording();
  final image = await pic.toImage(1280, 720);
  final pixels = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  pic.dispose();
  return Uint8List.fromList([1, ...pixels!.buffer.asUint8List()]);
}

void main() {
  setUpAll(setUpGoldens);
  testWidgets('call preview with simulated portraits and counters', (
    tester,
  ) async {
    setLocale('ro');
    const pip = MethodChannel('messenger/callPip');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pip,
      (m) async => m.method == 'supported' ? true : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pip,
        null,
      ),
    );
    const clock = 100000;
    final state = RipploState()
      ..contacts = {
        'alice': {'id': 'alice', 'name': 'Ana'},
      }
      ..call = {
        'id': 'demo',
        'peer': 'alice',
        'status': 'active',
        'startedAt': clock - 44000,
        'videoCapable': true,
        'cameraOn': true,
        'videoLevel': 3,
        'speaker': true,
        'directRtc': true,
        'videoStats': {
          'fps': 59,
          'cap': 60,
          'cameraCap': 60,
          'inputFps': 60,
          'width': 1280,
          'height': 720,
          'rxWidth': 1280,
          'rxHeight': 720,
          'codec': 'VP8',
          'kbps': 5120,
        },
        'mediaRoute': 'wifi',
        'callMedium': 'lan',
        'muted': false,
      };
    var medium = 'lan';
    final video = CallVideo(
      AndroidCallCamera(),
      (_) {},
      (_, _) async => true,
      () => 3,
      hd: true,
      speed: () => 14400,
      medium: () => medium,
    );
    video.local.value = await tester.runAsync(() => picture(2));
    video.remote.value = await tester.runAsync(() => picture(9));
    video.sentFps = 30;
    video.receivedFps = 58;
    final key = GlobalKey();
    await pumpScreen(
      tester,
      CallOverlay(
        state: state,
        video: video,
        onKeepAwake: (_) {},
        onRing: (_) {},
      ),
      wrap: (child) => RepaintBoundary(key: key, child: child),
      theme: Brightness.dark,
      settle: false,
      nowMs: clock,
    );
    Future<void> save(String name) async {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 170)),
      );
      await tester.pump();
      expect(find.textContaining('HD 720p'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final im = await boundary.toImage(pixelRatio: 1.5);
        final data = await im.toByteData(format: ui.ImageByteFormat.png);
        File(
          'docs/webrtc-0.66.68-$name.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        im.dispose();
      });
    }

    await save('compact');
    await tester.tap(find.byKey(const ValueKey('callVideoStatus')));
    await save('wifi');
    expect(find.text('Cameră · 60 FPS'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('callVideoStatus')));
    expect(find.text('Wi-Fi LAN'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('callThumbnail')));
    medium = 'mobile';
    state.call = {
      ...?state.call,
      'callMedium': 'mobile',
      'simplexCall': true,
      'internetPath': 'mobile',
      'mediaRoute': 'mobile',
      'videoStats': {'fps': 44, 'cameraCap': 60, 'cap': 45},
      'uploadLimited': true,
    };
    video.receivedFps = 44;
    video.sentFps = 28;
    await save('mobile');
    expect(find.text('Trimitere lentă'), findsOneWidget);
    state.call = {...?state.call, 'uploadLimited': false, 'viaTurn': true};
    await tester.tap(find.byKey(const ValueKey('callThumbnail')));
    tester.view.physicalSize = const Size(2048, 1440);
    await tester.pump(const Duration(milliseconds: 300));
    await save('tablet');
    expect(find.textContaining('TURN'), findsWidgets);
    expect(find.text('Trimitere lentă'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    video.close();
  });
}
