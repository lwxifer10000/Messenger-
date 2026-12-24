import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/ui/components/chat_document.dart';
import 'package:ripplo/ui/views/contact_profile_view.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_video.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'services/sec_mesh.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

class _Player extends VideoPlayerPlatform {
  Size size = const Size(1920, 1080);
  late StreamController<VideoEvent> events;
  int opens = 0;
  bool playing = false;
  bool disposed = false;
  bool defer = false;
  bool fail = false;
  bool rejectSeek = false;
  Duration position = Duration.zero;
  int positionReads = 0;
  Completer<Duration>? positionGate;
  Completer<void>? pauseGate;
  Completer<void>? seekGate;
  final seeks = <Duration>[];
  int playCalls = 0;
  bool seekInProgress = false;

  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    opens++;
    events = StreamController<VideoEvent>();
    disposed = false;
    position = Duration.zero;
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
    return opens;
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
  Future<void> play(int playerId) async {
    playCalls++;
    playing = true;
  }

  @override
  Future<void> pause(int playerId) async {
    playing = false;
    await pauseGate?.future;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<Duration> getPosition(int playerId) async {
    positionReads++;
    return positionGate?.future ?? Future.value(position);
  }

  @override
  Future<void> seekTo(int playerId, Duration value) async {
    seeks.add(value);
    if (rejectSeek) throw PlatformException(code: 'not_seekable');
    seekInProgress = true;
    await seekGate?.future;
    if (playerId != opens) return;
    position = value;
    seekInProgress = false;
  }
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
    api.core.dbOrNull = Db(MemoryRawStore(), Vault(Uint8List(32)));
    cache = Directory.systemTemp.createTempSync('messenger_video_');
    final original = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = player = _Player();
    addTearDown(() {
      api.core.dbOrNull = null;
      VideoPlayerPlatform.instance = original;
      cache.deleteSync(recursive: true);
    });
  });
  bool cleared() => cache.listSync(recursive: true).whereType<File>().isEmpty;

  void mockCache(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => cache.path,
    );
  }

  Future<void> open(WidgetTester tester, {bool sent = false}) async {
    mockCache(tester);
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

  for (final group in [false, true]) {
    testWidgets(
      'swipe mixed received album without leaving chat group=$group',
      (tester) async {
        mockCache(tester);
        final sc = scene(group ? 'chat-group' : 'chat-empty');
        final id = group ? kGroupId : sc.id!;
        final s = sc.state;
        final photo = fixturePng(90, 80);
        s.messages[id] = s.list<Msg>([
          for (int i = 0; i < 7; i++)
            {
              'id': 'album-$i',
              'from': group ? kBobId : id,
              'chatId': id,
              'ts': sc.nowMs - 1000 + i,
              'status': 'received',
              'album': '${'f' * 32}:$i',
              'att': i == 1
                  ? {
                      'kind': 'video',
                      'mime': 'video/mp4',
                      'size': 3,
                      'bytes': Uint8List(3),
                    }
                  : {
                      'kind': 'image',
                      'mime': 'image/png',
                      'size': photo.length,
                      'bytes': photo,
                    },
            },
        ]);
        await pumpScreen(
          tester,
          ChatView(id: id, state: s, live: false),
          theme: Brightness.dark,
          scene: sc,
        );
        expect(find.text('+2'), findsOneWidget);
        await tester.tap(
          find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                w.properties.label == '${t("photoMessage")} 3/7',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('3 / 7'), findsOneWidget);
        expect(player.opens, 0);
        Future<void> swipe(int direction, int target) async {
          await tester.dragFrom(
            const Offset(206, 360),
            Offset(direction * 300.0, 0),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump();
          expect(find.text('$target / 7'), findsOneWidget);
        }

        await swipe(1, 2);
        await _until(tester, () => player.playing);
        expect(player.opens, 1);
        await swipe(-1, 3);
        await _until(tester, () => player.disposed && cleared());
        for (int i = 4; i <= 7; i++) {
          await swipe(-1, i);
        }
        await swipe(-1, 7);
        await swipe(1, 6);
        await tester.pumpAndSettle();
        expect(player.opens, 1);
        await tester.tapAt(const Offset(206, 360));
        await tester.pumpAndSettle();
        expect(find.text('6 / 7'), findsNothing);
        expect(find.text('+2'), findsOneWidget);
      },
    );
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
        await tester.tap(find.byType(Slider));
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

  Offset bar(WidgetTester tester, double fraction) {
    final rect = tester.getRect(find.byType(Slider));
    return Offset(rect.left + rect.width * fraction, rect.center.dy);
  }

  Future<void> finish(WidgetTester tester) async {
    player.events.add(VideoEvent(eventType: VideoEventType.completed));
    await tester.pump();
    expect(player.position, const Duration(seconds: 20));
    expect(player.playing, isFalse);
    player.seeks.clear();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await _until(tester, () => player.disposed && cleared());
  }

  Future<void> rewind(WidgetTester tester) async {
    final drag = await tester.startGesture(bar(tester, .98));
    await drag.moveTo(bar(tester, .6));
    await tester.pump();
    await drag.moveTo(bar(tester, .25));
    await tester.pump();
    await drag.up();
    await tester.pump();
  }

  double progress(WidgetTester tester) =>
      tester.widget<Slider>(find.byType(Slider)).value;

  for (final paused in [true, false]) {
    testWidgets('a late end position cannot undo a rewind (paused=$paused)', (
      tester,
    ) async {
      await open(tester, sent: paused);
      final stale = player.positionGate = Completer<Duration>();
      await tester.pump(const Duration(milliseconds: 110));
      expect(player.positionReads, greaterThan(0));
      player.positionGate = null;
      if (paused) {
        await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
        await tester.pump();
      }
      await rewind(tester);
      expect(progress(tester), closeTo(.25, .003));
      stale.complete(const Duration(seconds: 20));
      await tester.pump();
      await tester.pump();
      final selected = progress(tester);
      if (paused) {
        await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
        await tester.pump();
      }
      final resumed = player.position;
      final seeks = player.seeks.length;
      await close(tester);
      expect(selected, closeTo(.25, .003));
      expect(resumed.inMilliseconds, closeTo(5000, 50));
      expect(seeks, 1);
    });
  }

  testWidgets('a slow position poll cannot pile up or block a new seek', (
    tester,
  ) async {
    await open(tester);
    final stale = player.positionGate = Completer<Duration>();
    final initial = player.positionReads;
    await tester.pump(const Duration(milliseconds: 550));
    final pending = player.positionReads - initial;
    player.positionGate = null;
    await rewind(tester);
    player.position = const Duration(seconds: 6);
    await tester.pump(const Duration(milliseconds: 150));
    final latest = progress(tester);
    stale.complete(const Duration(seconds: 18));
    await tester.pump();
    await tester.pump();
    final afterReply = progress(tester);
    await close(tester);
    expect(pending, 1);
    expect(latest, closeTo(.30, .003));
    expect(afterReply, closeTo(.30, .003));
  });

  testWidgets(
    'interrupted drag commits the selected point and releases the bar',
    (tester) async {
      await open(tester);
      final drag = await tester.startGesture(bar(tester, .95));
      await drag.moveTo(bar(tester, .65));
      await tester.pump();
      await drag.moveTo(bar(tester, .25));
      await tester.pump();
      expect(player.playing, isFalse);
      await drag.cancel();
      await tester.pump();
      final resumed = player.playing;
      final target = player.position;
      await tester.tapAt(bar(tester, .6));
      await tester.pump();
      final next = player.position;
      await close(tester);
      expect(resumed, isTrue);
      expect(target.inMilliseconds, closeTo(5000, 50));
      expect(next.inMilliseconds, closeTo(12000, 50));
    },
  );

  testWidgets('a stale response cannot clear the new pending read', (
    tester,
  ) async {
    await open(tester);
    final old = player.positionGate = Completer<Duration>();
    await tester.pump(const Duration(milliseconds: 110));
    await rewind(tester);
    final fresh = player.positionGate = Completer<Duration>();
    await tester.pump(const Duration(milliseconds: 110));
    final reads = player.positionReads;
    old.complete(const Duration(seconds: 19));
    await tester.pump(const Duration(milliseconds: 200));
    expect(player.positionReads, reads);
    expect(progress(tester), closeTo(.25, .003));
    fresh.complete(const Duration(seconds: 6));
    await tester.pump();
    await tester.pump();
    expect(progress(tester), closeTo(.3, .003));
    await close(tester);
  });

  testWidgets('closing while reading the position ignores a released decoder', (
    tester,
  ) async {
    await open(tester);
    final gate = player.positionGate = Completer<Duration>();
    await tester.pump(const Duration(milliseconds: 110));
    await close(tester);
    gate.completeError(PlatformException(code: 'disposed'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(player.playing, isFalse);
  });

  testWidgets(
    'pause shows the selected time and duration without blocking play',
    (tester) async {
      await open(tester);
      await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
      await tester.pump();
      await rewind(tester);
      await tester.pump(const Duration(seconds: 1));
      final label = find.text('0:05 / 0:20');
      expect(label, findsOneWidget);
      expect(
        tester.getBottomLeft(label).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(Slider)).dy),
      );
      await tester.tapAt(tester.getCenter(label));
      await tester.pump();
      expect(player.playing, isTrue);
      expect(label, findsNothing);
      await finish(tester);
      await tester.pump();
      expect(find.text('0:20 / 0:20'), findsOneWidget);
      await close(tester);
    },
  );

  for (final tap in [true, false]) {
    testWidgets('rewind after completion resumes by ${tap ? "tap" : "drag"}', (
      tester,
    ) async {
      await open(tester, sent: tap);
      await finish(tester);
      if (tap) {
        await tester.tapAt(bar(tester, .25));
        await tester.pump();
      } else {
        await rewind(tester);
      }
      expect(player.position.inMilliseconds, closeTo(5000, 50));
      expect(player.playing, isTrue);
      expect(player.seeks, hasLength(1));
      await close(tester);
    });
  }

  testWidgets(
    'rewind during playback waits for the final seek before resuming',
    (tester) async {
      await open(tester);
      player.position = const Duration(seconds: 17);
      await tester.pump(const Duration(milliseconds: 150));
      final gate = player.seekGate = Completer<void>();
      await rewind(tester);
      expect(player.seekInProgress, isTrue);
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        closeTo(.25, .003),
      );
      expect(player.playing, isFalse);
      expect(player.seeks, hasLength(1));
      gate.complete();
      await tester.pump();
      expect(player.position.inMilliseconds, closeTo(5000, 50));
      expect(player.playing, isTrue);
      await close(tester);
    },
  );

  testWidgets('manual pause survives rewinding until the user presses play', (
    tester,
  ) async {
    await open(tester);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    await rewind(tester);
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playing, isFalse);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    expect(player.playing, isTrue);
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    await close(tester);
  });

  testWidgets('two rapid seeks use last target without resuming in between', (
    tester,
  ) async {
    await open(tester);
    await finish(tester);
    final gate = player.seekGate = Completer<void>();
    await tester.tapAt(bar(tester, .6));
    await tester.pump();
    await tester.tapAt(bar(tester, .25));
    await tester.pump();
    expect(player.seeks, hasLength(1));
    gate.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playCalls, 2);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('closing during a pending rewind never restarts audio', (
    tester,
  ) async {
    await open(tester);
    await finish(tester);
    final gate = player.seekGate = Completer<void>();
    await tester.tapAt(bar(tester, .25));
    await tester.pump();
    await close(tester);
    gate.complete();
    await tester.pump();
    expect(player.playCalls, 1);
    expect(player.playing, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pause requested while the rewind is pending wins', (
    tester,
  ) async {
    await open(tester);
    final gate = player.seekGate = Completer<void>();
    await rewind(tester);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    gate.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playing, isFalse);
    await close(tester);
  });

  void leave(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  }

  void returnToApp(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  testWidgets('a pending rewind only resumes on returning to the app', (
    tester,
  ) async {
    await open(tester);
    final gate = player.seekGate = Completer<void>();
    await rewind(tester);
    leave(tester);
    gate.complete();
    await tester.pump();
    expect(player.playing, isFalse);
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    returnToApp(tester);
    await tester.pump();
    expect(player.playing, isTrue);
    expect(player.playCalls, 2);
    expect(player.seeks, hasLength(1));
    await close(tester);
  });

  testWidgets('initialization in the background defers autoplay', (
    tester,
  ) async {
    player.defer = true;
    await open(tester);
    leave(tester);
    player.events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: player.size,
        duration: const Duration(seconds: 20),
      ),
    );
    await tester.pump();
    final callsWhileAway = player.playCalls;
    returnToApp(tester);
    await tester.pump();
    expect(callsWhileAway, 0);
    expect(player.playCalls, 1);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('replay from the last frame waits for the app to return', (
    tester,
  ) async {
    await open(tester, sent: true);
    await finish(tester);
    final gate = player.seekGate = Completer<void>();
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    expect(player.seekInProgress, isTrue);
    leave(tester);
    gate.complete();
    await tester.pump();
    final callsWhileAway = player.playCalls;
    returnToApp(tester);
    await tester.pump();
    expect(callsWhileAway, 1);
    expect(player.playCalls, 2);
    expect(player.position, Duration.zero);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets(
    'pause survives a quick switch and a second trip to the background',
    (tester) async {
      await open(tester);
      leave(tester);
      await tester.pump();
      expect(player.playing, isFalse);
      returnToApp(tester);
      await tester.pump();
      expect(player.playCalls, 2);
      await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(player.playing, isFalse);
      leave(tester);
      returnToApp(tester);
      await tester.pump();
      expect(player.playCalls, 2);
      expect(player.playing, isFalse);
      await close(tester);
    },
  );

  testWidgets('returning before a pending seek finishes waits for the target', (
    tester,
  ) async {
    await open(tester);
    final gate = player.seekGate = Completer<void>();
    await rewind(tester);
    leave(tester);
    returnToApp(tester);
    await tester.pump();
    expect(player.playCalls, 1);
    gate.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playCalls, 2);
    await close(tester);
  });

  testWidgets('a finished clip stays at the end after switching apps', (
    tester,
  ) async {
    await open(tester);
    await finish(tester);
    leave(tester);
    returnToApp(tester);
    await tester.pump();
    expect(player.playCalls, 1);
    expect(player.playing, isFalse);
    expect(player.position, const Duration(seconds: 20));
    await close(tester);
  });

  testWidgets('closing the viewer cancels a delayed return to playback', (
    tester,
  ) async {
    await open(tester);
    final gate = player.pauseGate = Completer<void>();
    leave(tester);
    returnToApp(tester);
    await tester.pump();
    expect(player.playCalls, 1);
    await close(tester);
    gate.complete();
    await tester.pump();
    expect(player.playing, isFalse);
    expect(player.playCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a manual pause during a seek survives leaving the app', (
    tester,
  ) async {
    await open(tester, sent: true);
    final gate = player.seekGate = Completer<void>();
    await rewind(tester);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    leave(tester);
    gate.complete();
    await tester.pump();
    returnToApp(tester);
    await tester.pump();
    expect(player.playCalls, 1);
    expect(player.playing, isFalse);
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    expect(player.playCalls, 2);
    expect(player.seeks, hasLength(1));
    await close(tester);
  });

  testWidgets('holding the thumb pauses the clip until release near the end', (
    tester,
  ) async {
    await open(tester);
    player.position = const Duration(milliseconds: 19800);
    await tester.pump(const Duration(milliseconds: 130));
    final drag = await tester.startGesture(bar(tester, .99));
    await drag.moveTo(bar(tester, .65));
    await tester.pump(const Duration(milliseconds: 450));
    expect(player.playing, isFalse);
    expect(player.seeks, isEmpty);
    await drag.moveTo(bar(tester, .25));
    await tester.pump();
    expect(player.seeks, isEmpty);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.label, '0:05 / 0:20');
    expect(slider.showValueIndicator, ShowValueIndicator.never);
    expect(find.text('0:05 / 0:20'), findsOneWidget);
    await drag.up();
    await tester.pump();
    expect(player.seeks, hasLength(1));
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('rewind to the first frame from a completed video', (
    tester,
  ) async {
    await open(tester, sent: true);
    await finish(tester);
    final drag = await tester.startGesture(bar(tester, .99));
    await drag.moveTo(bar(tester, .55));
    await drag.moveTo(bar(tester, -.1));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(player.position, Duration.zero);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('a slow pause during the drag is awaited before the final seek', (
    tester,
  ) async {
    await open(tester);
    final gate = player.pauseGate = Completer<void>();
    final drag = await tester.startGesture(bar(tester, .95));
    await drag.moveTo(bar(tester, .6));
    await tester.pump();
    expect(player.playing, isFalse);
    await drag.moveTo(bar(tester, .25));
    await drag.up();
    await tester.pump();
    expect(player.seeks, isEmpty);
    player.pauseGate = null;
    gate.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('the completion callback cannot undo an immediate rewind', (
    tester,
  ) async {
    await open(tester);
    player.position = const Duration(milliseconds: 19800);
    await tester.pump(const Duration(milliseconds: 150));
    final gate = player.pauseGate = Completer<void>();
    player.events.add(VideoEvent(eventType: VideoEventType.completed));
    await tester.pump();
    await tester.tapAt(bar(tester, .25));
    await tester.pump();
    player.pauseGate = null;
    gate.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playing, isTrue);
    await close(tester);
  });

  for (final paused in [false, true]) {
    testWidgets(
      'a late completion during rewind preserves the target (paused=$paused)',
      (tester) async {
        await open(tester, sent: paused);
        player.position = const Duration(milliseconds: 19900);
        await tester.pump(const Duration(milliseconds: 120));
        if (paused) {
          await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
          await tester.pump();
        }
        final gate = player.seekGate = Completer<void>();
        await rewind(tester);
        expect(player.seekInProgress, isTrue);
        player.events.add(VideoEvent(eventType: VideoEventType.completed));
        await tester.pump();
        gate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final selected = progress(tester);
        final resumed = player.playing;
        await close(tester);
        expect(selected, closeTo(.25, .003));
        expect(resumed, !paused);
        expect(player.seeks, hasLength(1));
      },
    );
  }

  testWidgets(
    'a delayed completion pause cannot seek past the latest of three rewinds',
    (tester) async {
      await open(tester);
      final firstSeek = player.seekGate = Completer<void>();
      await tester.tapAt(bar(tester, .95));
      await tester.pump();
      final latePause = player.pauseGate = Completer<void>();
      player.events.add(VideoEvent(eventType: VideoEventType.completed));
      await tester.pump();
      await tester.tapAt(bar(tester, .65));
      await tester.tapAt(bar(tester, .25));
      await tester.pump();
      firstSeek.complete();
      await tester.pump();
      final startedEarly = player.playing;
      latePause.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final resumed = player.playing;
      final selected = progress(tester);
      await close(tester);
      expect(startedEarly, isFalse);
      expect(resumed, isTrue);
      expect(selected, closeTo(.25, .003));
      expect(player.seeks, hasLength(2));
      expect(player.playCalls, 2);
    },
  );

  testWidgets(
    'late completion pause waits for focus and cannot override rewind',
    (tester) async {
      await open(tester);
      final seek = player.seekGate = Completer<void>();
      await rewind(tester);
      final pause = player.pauseGate = Completer<void>();
      player.events.add(VideoEvent(eventType: VideoEventType.completed));
      await tester.pump();
      leave(tester);
      seek.complete();
      await tester.pump();
      returnToApp(tester);
      await tester.pump();
      final startedEarly = player.playing;
      pause.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final resumed = player.playing;
      final selected = progress(tester);
      await close(tester);
      expect(startedEarly, isFalse);
      expect(resumed, isTrue);
      expect(selected, closeTo(.25, .003));
      expect(player.seeks, hasLength(1));
    },
  );

  Finder retryButton() => find.descendant(
    of: find.byType(ChatVideoViewer),
    matching: find.textContaining(t('retry')),
  );

  Future<void> retry(WidgetTester tester) async {
    await _until(tester, () => player.disposed && cleared());
    expect(retryButton(), findsOneWidget);
    final opens = player.opens;
    player.fail = false;
    player.defer = false;
    await tester.tap(retryButton());
    await tester.pump();
    await _until(tester, () => player.opens > opens);
    await tester.pump();
    expect(player.opens, opens + 1);
    expect(find.byType(ChatVideoViewer), findsOneWidget);
    expect(retryButton(), findsNothing);
  }

  testWidgets('a real end after a rewind still stops at the last frame', (
    tester,
  ) async {
    await open(tester);
    await rewind(tester);
    await finish(tester);
    await tester.pump();
    expect(progress(tester), 1);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    expect(player.position, Duration.zero);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('a completion pause timeout keeps the rewind target on retry', (
    tester,
  ) async {
    await open(tester);
    final seek = player.seekGate = Completer<void>();
    await rewind(tester);
    final pause = player.pauseGate = Completer<void>();
    player.events.add(VideoEvent(eventType: VideoEventType.completed));
    await tester.pump();
    seek.complete();
    await tester.pump(const Duration(seconds: 9));
    await tester.pump();
    expect(find.text('Reîncearcă de la 0:05'), findsOneWidget);
    player.pauseGate = null;
    player.seekGate = null;
    await retry(tester);
    pause.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    expect(player.playing, isTrue);
    expect(player.seeks, hasLength(2));
    await close(tester);
  });

  testWidgets('a decoder failure can be retried inside the viewer', (
    tester,
  ) async {
    player.fail = true;
    await open(tester);
    await retry(tester);
    expect(player.playing, isTrue);
    expect(player.playCalls, 1);
    await close(tester);
  });

  testWidgets('a stalled decoder can be retried without leaving chat', (
    tester,
  ) async {
    player.defer = true;
    await open(tester);
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();
    expect(find.text(t('videoTimeout')), findsOneWidget);
    await tester.pump();
    expect(retryButton(), findsOneWidget);
    await retry(tester);
    expect(player.playing, isTrue);
    await close(tester);
  });

  for (final paused in [true, false]) {
    testWidgets(
      'retry after a stalled seek restores the latest target (paused=$paused)',
      (tester) async {
        await open(tester, sent: paused);
        if (paused) {
          await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
          await tester.pump();
        }
        final gate = player.seekGate = Completer<void>();
        await tester.tapAt(bar(tester, .7));
        await tester.pump();
        await rewind(tester);
        await tester.pump(const Duration(seconds: 3));
        expect(retryButton(), findsNothing);
        await tester.pump(const Duration(seconds: 6));
        await tester.pump();
        expect(retryButton(), findsOneWidget);
        expect(player.playing, isFalse);
        player.seekGate = null;
        await retry(tester);
        expect(player.position.inMilliseconds, closeTo(5000, 50));
        expect(player.playing, !paused);
        final calls = player.playCalls;
        gate.complete();
        await tester.pump();
        await tester.pump();
        expect(player.playCalls, calls);
        expect(progress(tester), closeTo(.25, .003));
        expect(player.opens, 2);
        await close(tester);
      },
    );
  }

  testWidgets('error while playing retries from last confirmed position', (
    tester,
  ) async {
    await open(tester);
    player.position = const Duration(seconds: 8);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    player.events.addError(
      PlatformException(code: 'decoder', message: 'offline'),
    );
    await tester.pump();
    await tester.pump();
    expect(retryButton(), findsOneWidget);
    await retry(tester);
    expect(player.position, const Duration(seconds: 8));
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('a stalled position read does not keep the player stuck', (
    tester,
  ) async {
    await open(tester);
    final gate = player.positionGate = Completer<Duration>();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(retryButton(), findsOneWidget);
    player.positionGate = null;
    await retry(tester);
    gate.complete(const Duration(seconds: 20));
    await tester.pump();
    await tester.pump();
    expect(player.playing, isTrue);
    expect(progress(tester), 0);
    await close(tester);
  });

  testWidgets('a retry in progress stays silent after leaving the app', (
    tester,
  ) async {
    player.fail = true;
    await open(tester, sent: true);
    await _until(tester, () => player.disposed && cleared());
    player.fail = false;
    player.defer = true;
    await tester.tap(retryButton());
    await tester.tap(retryButton());
    await tester.pump();
    await _until(tester, () => player.opens == 2);
    leave(tester);
    player.events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: player.size,
        duration: const Duration(seconds: 20),
      ),
    );
    await tester.pump();
    expect(player.playCalls, 0);
    returnToApp(tester);
    await tester.pump();
    expect(player.opens, 2);
    expect(player.playCalls, 1);
    await close(tester);
  });

  testWidgets('a discarded poll timeout cannot interrupt a successful rewind', (
    tester,
  ) async {
    await open(tester);
    final stale = player.positionGate = Completer<Duration>();
    await tester.pump(const Duration(milliseconds: 150));
    player.positionGate = null;
    await rewind(tester);
    expect(player.position.inMilliseconds, closeTo(5000, 50));
    // Advance the simulated clock and the video together for longer
    // than the old read deadline. This playback is not stalled.
    for (var second = 6; second <= 15; second++) {
      player.position = Duration(seconds: second);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    expect(retryButton(), findsNothing);
    expect(player.playing, isTrue);
    expect(progress(tester), closeTo(.75, .003));
    stale.completeError(PlatformException(code: 'late'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('an exception during a position read is recoverable', (
    tester,
  ) async {
    await open(tester);
    final read = player.positionGate = Completer<Duration>();
    await tester.pump(const Duration(milliseconds: 150));
    player.positionGate = null;
    read.completeError(PlatformException(code: 'read'));
    await tester.pump();
    await tester.pump();
    expect(find.text(t('videoFailed')), findsOneWidget);
    await retry(tester);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets('a repeated seek failure can be bypassed without leaving chat', (
    tester,
  ) async {
    await open(tester);
    player.rejectSeek = true;
    await rewind(tester);
    await _until(tester, () => player.disposed && cleared());
    expect(find.text(t('videoFailed')), findsOneWidget);
    await tester.tap(retryButton());
    await tester.pump();
    await _until(
      tester,
      () => player.opens == 2 && player.disposed && cleared(),
    );
    expect(player.seeks, hasLength(2));
    expect(find.text('Reîncearcă de la 0:05'), findsOneWidget);
    await tester.tap(find.text('Redă de la început'));
    await tester.pump();
    await _until(tester, () => player.opens == 3 && player.playing);
    expect(player.position, Duration.zero);
    expect(player.seeks, hasLength(2));
    expect(player.playCalls, 2);
    await close(tester);
  });

  testWidgets('a failure before playback offers only retry', (tester) async {
    player.fail = true;
    await open(tester);
    await _until(tester, () => player.disposed && cleared());
    expect(find.text(t('retry')), findsOneWidget);
    expect(find.text(t('videoFromStart')), findsNothing);
    await close(tester);
  });

  testWidgets('start over after a paused seek timeout ignores a late reply', (
    tester,
  ) async {
    await open(tester, sent: true);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    final gate = player.seekGate = Completer<void>();
    await rewind(tester);
    await tester.pump(const Duration(seconds: 9));
    await _until(tester, () => player.disposed && cleared());
    expect(find.text('Reîncearcă de la 0:05'), findsOneWidget);
    await tester.tap(find.text(t('videoFromStart')));
    await tester.tap(find.text(t('videoFromStart')));
    await tester.pump();
    await _until(tester, () => player.opens == 2 && player.playing);
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(player.position, Duration.zero);
    expect(player.seeks, hasLength(1));
    expect(player.playCalls, 2);
    expect(player.opens, 2);
    expect(player.playing, isTrue);
    await close(tester);
  });

  testWidgets(
    'start over waits for the foreground and discards the old target',
    (tester) async {
      await open(tester);
      player.rejectSeek = true;
      await rewind(tester);
      await _until(tester, () => player.disposed && cleared());
      player.defer = true;
      await tester.tap(find.text(t('videoFromStart')));
      await tester.pump();
      await _until(tester, () => player.opens == 2);
      leave(tester);
      player.events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          size: player.size,
          duration: const Duration(seconds: 20),
        ),
      );
      await tester.pump();
      expect(player.playing, isFalse);
      returnToApp(tester);
      await tester.pump();
      expect(player.playing, isTrue);
      expect(player.position, Duration.zero);
      expect(player.seeks, hasLength(1));
      player.events.addError(
        PlatformException(code: 'test', message: 'decoder'),
      );
      await tester.pump();
      await _until(tester, () => player.disposed && cleared());
      expect(find.text(t('videoFromStart')), findsNothing);
      expect(find.text(t('retry')), findsOneWidget);
      await close(tester);
    },
  );

  Future<void> startBuffering(WidgetTester tester) async {
    player.events.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    player.events.add(
      VideoEvent(
        eventType: VideoEventType.isPlayingStateUpdate,
        isPlaying: false,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> endBuffering(WidgetTester tester) async {
    player.events.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
    player.events.add(
      VideoEvent(
        eventType: VideoEventType.isPlayingStateUpdate,
        isPlaying: player.playing,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('buffered rewind can be paused before the first frame', (
    tester,
  ) async {
    await open(tester, sent: true);
    await rewind(tester);
    await startBuffering(tester);
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();
    await endBuffering(tester);
    final stillPlaying = player.playing;
    final calls = player.playCalls;
    await close(tester);
    expect(stillPlaying, isFalse);
    expect(calls, 2);
  });

  testWidgets('buffered rewind stops at focus loss before Android pauses', (
    tester,
  ) async {
    await open(tester);
    await rewind(tester);
    await startBuffering(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await endBuffering(tester);
    final playedWhileAway = player.playing;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final calls = player.playCalls;
    final resumed = player.playing;
    await close(tester);
    expect(playedWhileAway, isFalse);
    expect(resumed, isTrue);
    expect(calls, 3);
  });

  testWidgets('buffered rewind resumes after returning from the background', (
    tester,
  ) async {
    await open(tester);
    await rewind(tester);
    await startBuffering(tester);
    leave(tester);
    await tester.pump();
    await endBuffering(tester);
    expect(player.playing, isFalse);
    returnToApp(tester);
    await tester.pump();
    final resumed = player.playing;
    final calls = player.playCalls;
    await close(tester);
    expect(resumed, isTrue);
    expect(calls, 3);
    expect(player.position.inMilliseconds, closeTo(5000, 50));
  });

  testWidgets(
    'frozen playback after a rewind offers recovery despite successful position reads',
    (tester) async {
      await open(tester);
      await rewind(tester);
      final initial = player.positionReads;
      await tester.pump(const Duration(seconds: 9));
      await tester.pump();
      expect(player.positionReads, greaterThan(initial + 5));
      expect(find.text(t('videoTimeout')), findsOneWidget);
      expect(find.text('Reîncearcă de la 0:05'), findsOneWidget);
      await retry(tester);
      expect(player.position.inMilliseconds, closeTo(5000, 50));
      expect(player.playing, isTrue);
      await close(tester);
    },
  );

  testWidgets('endless buffering after a rewind offers recovery', (
    tester,
  ) async {
    await open(tester);
    await rewind(tester);
    await startBuffering(tester);
    await tester.pump(const Duration(seconds: 9));
    await tester.pump();
    expect(find.text(t('videoTimeout')), findsOneWidget);
    expect(find.text('Reîncearcă de la 0:05'), findsOneWidget);
    await close(tester);
  });

  Finder loadingVideo() => find.descendant(
    of: find.byType(ChatVideoViewer),
    matching: find.byType(CircularProgressIndicator),
  );

  testWidgets(
    'short buffering clears the indicator as soon as playback advances',
    (tester) async {
      await open(tester);
      await rewind(tester);
      await startBuffering(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(loadingVideo(), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(loadingVideo(), findsOneWidget);
      await endBuffering(tester);
      player.position = const Duration(seconds: 6);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(loadingVideo(), findsNothing);
      expect(player.playCalls, 2);
      expect(progress(tester), closeTo(.3, .003));
      await close(tester);
    },
  );

  testWidgets(
    'pausing through the loading indicator survives the whole timeout',
    (tester) async {
      await open(tester);
      await startBuffering(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(loadingVideo(), findsOneWidget);
      await tester.tapAt(tester.getCenter(loadingVideo()));
      await tester.pump();
      expect(loadingVideo(), findsNothing);
      expect(player.playing, isFalse);
      await tester.pump(const Duration(seconds: 12));
      await endBuffering(tester);
      expect(retryButton(), findsNothing);
      expect(player.playing, isFalse);
      await close(tester);
    },
  );

  testWidgets('a second rewind during buffering pauses the pending playback', (
    tester,
  ) async {
    await open(tester);
    await rewind(tester);
    await startBuffering(tester);
    final gate = player.seekGate = Completer<void>();
    await tester.tapAt(bar(tester, .65));
    await tester.pump();
    expect(player.playing, isFalse);
    await endBuffering(tester);
    gate.complete();
    await tester.pump();
    expect(player.position.inMilliseconds, closeTo(13000, 50));
    expect(player.playing, isTrue);
    expect(player.playCalls, 3);
    await close(tester);
  });

  testWidgets(
    'the progress check is off in the background and after completion',
    (tester) async {
      await open(tester);
      await startBuffering(tester);
      await tester.pump(const Duration(seconds: 3));
      leave(tester);
      await tester.pump(const Duration(seconds: 12));
      await endBuffering(tester);
      returnToApp(tester);
      await tester.pump();
      expect(retryButton(), findsNothing);
      expect(player.playing, isTrue);
      await finish(tester);
      await tester.pump(const Duration(seconds: 12));
      expect(retryButton(), findsNothing);
      expect(loadingVideo(), findsNothing);
      expect(player.playing, isFalse);
      await close(tester);
    },
  );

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

  test('document video hints use only the last extension', () {
    for (final ext in ['MP4', 'm4v', 'webm', 'mkv', 'mov', '3GP']) {
      expect(videoMimeForName('clip.2026.$ext'), startsWith('video/'));
    }
    for (final name in [
      'mp4',
      'clip.mp4.zip',
      'clip.mkv.pdf',
      'clip',
      'clip.',
    ]) {
      expect(videoMimeForName(name), isNull);
    }
  });

  for (final profile in [false, true]) {
    for (final sent in [true, false]) {
      testWidgets('stored video document sent=$sent profile=$profile', (
        tester,
      ) async {
        mockCache(tester);
        final sc = scene('contact-verified');
        final id = sc.id!;
        final s = sc.state;
        final data = Uint8List.fromList([1, 2, 3, 4]);
        await api.core.db.putBin('blobs', 'clip', data);
        final name = sent ? 'Traseu.MP4' : 'Cascada.webm';
        s.messages[id] = s.list<Msg>([
          {
            'id': 'doc',
            'from': sent ? 'me' : id,
            'chatId': id,
            'ts': sc.nowMs - 1000,
            'status': sent ? 'delivered' : 'received',
            'att': {
              'kind': 'file',
              'name': name,
              'mime': 'application/octet-stream',
              'size': data.length,
              'attId': 'clip',
            },
          },
        ]);
        final saves = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          ChatDocuments.channel,
          (call) async {
            saves.add(call);
            return false;
          },
        );
        await pumpScreen(
          tester,
          profile
              ? ContactView(id: id, state: s, live: false)
              : ChatView(id: id, state: s, live: false),
          theme: Brightness.dark,
          scene: sc,
        );
        final tile = find.text(name);
        await tester.ensureVisible(tile);
        await tester.pump();
        expect(player.opens, 0);
        expect(cleared(), isTrue);
        await tester.tap(tile);
        await tester.pump();
        await _until(tester, () => player.playing);
        expect(
          tester.getSize(find.byType(VideoPlayer)).width,
          kScreenSize.width,
        );
        final cached = cache.listSync(recursive: true).whereType<File>().single;
        expect(cached.path, endsWith(sent ? '.mp4' : '.webm'));
        expect(cached.readAsBytesSync(), data);
        expect(saves, isEmpty);
        expect(s.msgs(id)!.single.att!.bytes, isNull);
        await tester.binding.handlePopRoute();
        await tester.pump();
        await _until(tester, () => player.disposed && cleared());
        expect(tile, findsOneWidget);
        if (!profile) {
          await tester.tap(find.bySemanticsLabel(t('documentSave')));
          await tester.pump();
          expect(saves.single.method, 'save');
          expect(saves.single.arguments, {'name': name, 'bytes': data});
          expect(player.opens, 1);
        }
      });
    }
  }

  testWidgets('contact gallery plays a standard clip and hides other files', (
    tester,
  ) async {
    mockCache(tester);
    final sc = scene('contact-verified');
    final s = sc.state;
    final id = sc.id!;
    s.messages[id] = s.list<Msg>([
      for (final kind in ['video', 'file'])
        {
          'id': kind,
          'from': id,
          'chatId': id,
          'ts': sc.nowMs - 1000,
          'status': 'received',
          'att': {
            'kind': kind,
            'name': 'film.mp4.pdf',
            'size': 3,
            'bytes': Uint8List(3),
            'mime': kind == 'file' ? 'application/octet-stream' : 'video/mp4',
          },
        },
    ]);
    await pumpScreen(
      tester,
      ContactView(id: id, state: s, live: false),
      theme: Brightness.light,
      scene: sc,
    );
    expect(find.text('film.mp4.pdf'), findsNothing);
    final tile = find.bySemanticsLabel(RegExp(t('videoMessage')));
    await tester.ensureVisible(tile);
    await tester.pump();
    await tester.tap(tile);
    await tester.pump();
    await _until(tester, () => player.playing);
    expect(tester.getSize(find.byType(ChatVideoViewer)), kScreenSize);
    await tester.tap(find.bySemanticsLabel(t('close')));
    await tester.pump();
    await _until(tester, () => player.disposed && cleared());
    expect(find.byType(ContactView), findsOneWidget);
  });
}
