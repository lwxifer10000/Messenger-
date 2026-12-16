import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'services/sec_mesh.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_video.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

class _Player extends VideoPlayerPlatform {
  Size size = const Size(1920, 1080);
  late final events = StreamController<VideoEvent>();
  int opens = 0;
  bool playing = false;
  bool disposed = false;
  bool defer = false;
  bool fail = false;
  Duration position = Duration.zero;

  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    opens++;
    if (fail) {
      events.addError(PlatformException(code: 'video', message: 'bad data'));
    } else if (!defer) {
      events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          size: size,
          duration: const Duration(seconds: 20),
        ),
      );
    }
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events.stream;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
  @override
  Future<void> dispose(int playerId) async {
    disposed = true;
    playing = false;
  }

  @override
  Future<void> play(int playerId) async => playing = true;
  @override
  Future<void> pause(int playerId) async => playing = false;
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Future<void> seekTo(int playerId, Duration value) async => position = value;
}

// File writes in the real attachment cache run outside Flutter's fake clock.
Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(ready(), isTrue);
}

void main() {
  setUpAll(() async {
    bridge.mesh = SecMesh();
    await setUpGoldens();
  });
  late _Player player;
  late Directory cache;
  setUp(() {
    locale.value = 'ro';
    cache = Directory.systemTemp.createTempSync('messenger_video_');
    final original = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = player = _Player();
    addTearDown(() {
      VideoPlayerPlatform.instance = original;
      cache.deleteSync(recursive: true);
    });
  });
  bool cleared() => cache.listSync(recursive: true).whereType<File>().isEmpty;

  Future<void> open(WidgetTester tester, {bool sent = false}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => cache.path,
    );
    final sc = scene('chat-empty');
    final id = sc.id!;
    final s = sc.state;
    s.messages[id] = s.list<Msg>([
      {
        'id': 'clip',
        'from': sent ? 'me' : id,
        'chatId': id,
        'ts': sc.nowMs - 1000,
        'status': sent ? 'delivered' : 'received',
        'att': {
          'kind': 'video',
          'mime': 'video/mp4',
          'size': 3,
          'bytes': Uint8List(3),
        },
      },
    ]);
    await pumpScreen(
      tester,
      ChatView(id: id, state: s, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(player.opens, 0);
    expect(
      tester.getSize(find.byType(VideoBubble)).width,
      lessThanOrEqualTo(240),
    );
    await tester.tap(find.byType(VideoBubble));
    await tester.pump();
    expect(tester.getSize(find.byType(ChatVideoViewer)), kScreenSize);
    await _until(tester, () => player.opens == 1);
    await tester.pump();
  }

  for (final sent in [true, false]) {
    testWidgets(
      '${sent ? "sent" : "received"} clip fits screen, rotates and closes',
      (tester) async {
        if (sent) player.size = const Size(360, 640);
        await open(tester, sent: sent);
        final video = find.byType(VideoPlayer);
        expect(player.playing, isTrue);
        expect(tester.getSize(video).width, kScreenSize.width);
        expect(
          tester.getSize(video).aspectRatio,
          closeTo(player.size.aspectRatio, .001),
        );
        expect(tester.getCenter(video), kScreenSize.center(Offset.zero));
        await tester.tapAt(tester.getCenter(video));
        await tester.pump();
        expect(player.playing, isFalse);
        await tester.tap(find.byType(VideoProgressIndicator));
        await tester.pump();
        expect(player.position.inMilliseconds, closeTo(10000, 50));
        await tester.tapAt(tester.getCenter(video));
        await tester.pump();
        expect(player.playing, isTrue);
        tester.view.physicalSize = const Size(1830, 824);
        await tester.pump();
        expect(tester.getSize(video).height, kScreenSize.width);
        expect(
          tester.getSize(video).aspectRatio,
          closeTo(player.size.aspectRatio, .001),
        );
        expect(player.opens, 1);
        expect(player.position.inMilliseconds, closeTo(10000, 50));
        if (sent) {
          await tester.tap(find.bySemanticsLabel(t('close')));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pump();
        expect(find.byType(ChatVideoViewer), findsNothing);
        expect(find.byType(ChatView), findsOneWidget);
        await _until(tester, () => player.disposed);
        expect(player.playing, isFalse);
        await _until(tester, cleared);
      },
    );
  }

  testWidgets('close while loading releases the player and temporary file', (
    tester,
  ) async {
    player.defer = true;
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await _until(tester, () => player.disposed);
    await _until(tester, cleared);
  });

  testWidgets('an invalid video shows a video error and cleans up', (
    tester,
  ) async {
    player.fail = true;
    await open(tester);
    expect(find.text(t('videoFailed')), findsOneWidget);
    await _until(tester, () => player.disposed);
    await _until(tester, cleared);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(ChatVideoViewer), findsNothing);
  });
}
