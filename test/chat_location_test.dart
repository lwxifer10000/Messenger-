import 'package:ripplo/ui/components/chat_live_session.dart';
import 'package:material_ui/material_ui.dart'
    show CustomPaint, AppLifecycleState, Stack, StackFit, ValueKey;
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/location_sheet.dart';
import 'package:ripplo/ui/shared_widgets.dart' show RIconBtn;
import 'package:ripplo/ui/views/conversation_view.dart';

import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  const channel = MethodChannel('messenger/chat_location');
  final sent = <String>[];
  setUp(() {
    sent.clear();
    locale.value = 'ro';
  });

  testWidgets(
    'A slow failure cannot permanently suppress valid four-second fixes',
    (tester) async {
      const channel = MethodChannel('messenger/chat_location');
      final m = tester.binding.defaultBinaryMessenger;
      var elapsed = 0, fresh = 0;
      final sends = <int>[];
      m.setMockMethodCallHandler(channel, (c) async {
        if (c.method != 'liveFix') return true;
        if (c.arguments['fresh'] == true) fresh++;
        return [45.0, 27, 6, elapsed == 0 ? 0 : 4000];
      });
      addTearDown(() => m.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        hasRoute: () => true,
        elapsedMs: () => elapsed,
        now: () => elapsed,
        failed: fail,
        publish: (p, v) async {
          if (p == null) return true;
          sends.add(elapsed);
          if (elapsed > 0) return true;
          await Future<void>.delayed(const Duration(seconds: 12));
          return false;
        },
      );
      addTearDown(session.dispose);
      session.start(15);
      await tester.pump();
      for (elapsed = 1000; elapsed <= 60000; elapsed += 1000) {
        await tester.pump(const Duration(seconds: 1));
      }

      session.stop();
      await tester.pump(const Duration(seconds: 15));
      expect(fresh, greaterThan(0));
      expect(sends.length, greaterThan(1));
    },
  );

  testWidgets(
    'Slow failed live sends continue on a nominally available route',
    (tester) async {
      const channel = MethodChannel('messenger/chat_location');
      final m = tester.binding.defaultBinaryMessenger;
      var elapsed = 0, fresh = 0;
      final sends = <int>[];
      m.setMockMethodCallHandler(channel, (c) async {
        if (c.method != 'liveFix') return true;
        if (c.arguments['fresh'] == true) fresh++;
        return [45.0, 27, 6, 0];
      });
      addTearDown(() => m.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        hasRoute: () => true,
        elapsedMs: () => elapsed,
        now: () => elapsed,
        failed: fail,
        publish: (p, v) async {
          if (p == null) return true;
          sends.add(elapsed);
          await Future<void>.delayed(const Duration(seconds: 5));
          return false;
        },
      );
      addTearDown(session.dispose);
      session.start(15);
      await tester.pump();
      for (elapsed = 1000; elapsed <= 60000; elapsed += 1000) {
        await tester.pump(const Duration(seconds: 1));
      }

      session.stop();
      await tester.pump(const Duration(seconds: 15));
      expect(sends, [0, 7000, 22000, 47000]);
      expect(fresh, 1);
    },
  );

  for (final mode in ['health', 'offline', 'slow']) {
    testWidgets('live sampling recovers from $mode', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      var elapsed = 0, healthChecks = 0, freshRequests = 0;
      final sends = <int>[];
      final blocked = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'liveHealth') {
          healthChecks++;
          return blocked.future;
        }
        if (call.method != 'liveFix') return true;
        if (mode == 'health' && elapsed > 0 && elapsed < 15000) return null;
        if (call.arguments['fresh'] == true) freshRequests++;
        return [
          45.0,
          27,
          6,
          mode == 'slow' && (elapsed < 13000 || call.arguments['fresh'] != true)
              ? 9000
              : 0,
        ];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        hasRoute: () => mode != 'offline' || elapsed >= 22000,
        elapsedMs: () => elapsed,
        now: () => elapsed,
        failed: fail,
        publish: (point, valid) async {
          if (point == null) return true;
          sends.add(elapsed);
          if (mode == 'slow') {
            await Future<void>.delayed(const Duration(seconds: 9));
            return sends.length > 1;
          }
          return mode != 'offline' || elapsed >= 22000;
        },
      );
      addTearDown(session.dispose);
      session.start(15);
      await tester.pump();
      for (var i = 1; i <= 25; i++) {
        elapsed = i * 1000;
        await tester.pump(const Duration(seconds: 1));
      }
      expect(session.active && session.ready, isTrue);
      if (mode == 'offline') expect(sends, [0, 5000, 15000, 22000]);
      if (mode == 'health') expect(healthChecks, 1);
      if (mode == 'slow') {
        expect(freshRequests, greaterThanOrEqualTo(3));
        expect(sends[1], 14000);
      }
      session.stop();
      blocked.complete('running');
      await tester.pump(const Duration(seconds: 15));
    });
  }
  testWidgets('live selection requires a separate confirmation', (
    tester,
  ) async {
    final starts = <int>[];
    await pumpScreen(
      tester,
      AttachmentSheet(
        recipient: 'Ana',
        dismiss: () {},
        pickMedia: () {},
        locationOnly: true,
        startLive: starts.add,
        sendPoint: (_) => fail('no static point'),
      ),
      theme: Brightness.dark,
    );
    expect(find.text(t('pasteCoords')), findsNothing);
    await tester.tap(find.text(t('chatLive')));
    await tester.pumpAndSettle();
    for (final label in [
      '15 min',
      '30 min',
      '1 h',
      '24 h',
      t('chatLiveUnlimited'),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(starts, isEmpty);
    }
    await tester.tap(find.text(t('chatLiveStart')));
    expect(starts, [0]);
  });
  testWidgets(
    'live duration ignores wall jumps and keeps GPS observation age',
    (tester) async {
      var wall = 100000;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'liveFix' ? [45.0, 27, 4, 8000] : true,
      );
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => wall,
        failed: fail,
        publish: (point, valid) async => valid(),
      );
      session.start(15);
      await tester.pump();
      expect(session.lastFix, 92000);
      wall += 3600000;
      await tester.pump(const Duration(seconds: 2));
      expect(session.active, isTrue);
      session.dispose();
      await tester.pump();
    },
  );
  testWidgets(
    'repeated channel timeouts withdraw once without restarting GPS',
    (tester) async {
      final platform = tester.binding.defaultBinaryMessenger;
      var reads = 0, stops = 0, withdrawals = 0;
      final errors = <String>[];
      final blocked = Completer<Object?>();
      platform.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'liveStop') stops++;
        if (call.method != 'liveFix') return true;
        if (++reads == 1) return [45.0, 27, 6, 0];
        return blocked.future;
      });
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => 10000000,
        failed: errors.add,
        publish: (point, valid) async {
          if (point == null) withdrawals++;
          return true;
        },
      );
      session.start(0);
      await tester.pump();
      for (var i = 0; i < 61; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(session.active, false);
      expect(errors, ['gpsTimeout']);
      expect([reads, stops, withdrawals], [6, 1, 1]);
      blocked.complete(null);
      await tester.pump();
      session.dispose();
    },
  );
  for (final mode in ['lostPrompt', 'alternating', 'noSignal', 'stopped']) {
    testWidgets('live location recovery $mode', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final blocked = Completer<Object?>();
      final errors = <String>[];
      var starts = 0, checks = 0, reads = 0, stops = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'liveStart':
            starts++;
            if (mode == 'lostPrompt') return blocked.future;
            return true;
          case 'livePermissionPending':
            return ++checks == 1;
          case 'liveHealth':
            return mode == 'lostPrompt' || mode == 'stopped'
                ? 'stopped'
                : 'running';
          case 'liveFix':
            reads++;
            if (mode == 'alternating' && reads.isOdd) return blocked.future;
            return null;
          case 'liveStop':
            stops++;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => 10000000,
        failed: errors.add,
        publish: (point, valid) async => fail('No GPS sample'),
      );
      session.start(15);
      await tester.pump();
      for (var i = 0; i < 75; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(starts, 1);
      expect(session.active, mode == 'noSignal');
      expect(stops, mode == 'noSignal' ? 0 : 1);
      expect(errors.length, stops);
      if (mode == 'lostPrompt') {
        expect(checks, 2);
        expect(reads, 0);
      }
      session.stop();
      blocked.complete(null);
      await tester.pump();
      session.dispose();
    });
  }
  for (final stall in [true, false]) {
    testWidgets(
      'stationary live updates survive clock rollback, GPS stall=$stall',
      (tester) async {
        final platform = tester.binding.defaultBinaryMessenger;
        final blocked = Completer<Object?>();
        var reads = 0, sends = 0, elapsed = 0;
        platform.setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'liveFix') return true;
          if (++reads == 2 && stall) return blocked.future;
          return [45.0, 27, 4, 0];
        });
        addTearDown(() => platform.setMockMethodCallHandler(channel, null));
        final session = ChatLiveSession(
          state: scene('chat-messages').state,
          peer: kBobId,
          allowed: () => true,
          now: () => 10000000 + elapsed - (elapsed >= 2000 ? 3600000 : 0),
          elapsedMs: () => elapsed,
          failed: fail,
          publish: (point, valid) async {
            if (point != null) sends++;
            return valid();
          },
        );
        session.start(0);
        await tester.pump();
        for (var i = 0; i < 21; i++) {
          elapsed += 1000;
          await tester.pump(const Duration(seconds: 1));
        }
        blocked.complete([46.0, 28, 4, 0]);
        await tester.pump();
        expect(session.sharedPoint?.lat, 45);
        expect(sends, greaterThanOrEqualTo(3));
        session.dispose();
        await tester.pump();
      },
    );
  }
  for (final minutes in [15, 30, 60, 1440, 0]) {
    testWidgets('live session expiry and withdrawal $minutes', (tester) async {
      var now = 1000;
      final samples = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'liveStart' ? true : [44.0, 26.0, 6],
      );
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => now,
        elapsedMs: () => now - 1000,
        failed: fail,
        publish: (point, valid) async {
          if (!valid()) return false;
          samples.add(point?.message ?? 'stop');
          return true;
        },
      );
      session.start(minutes);
      await tester.pump();
      expect(session.remaining, minutes == 0 ? null : minutes * 60);
      expect(samples, ['geo:44.00000,26.00000']);
      now += minutes == 0 ? 90000000 : minutes * 60000;
      await tester.pump(const Duration(seconds: 1));
      expect(session.active, minutes == 0);
      session.stop();
      await tester.pump();
      session.dispose();
      await tester.pump(const Duration(seconds: 10));
      expect(samples, ['geo:44.00000,26.00000', 'stop']);
    });
  }
  testWidgets('discard late GPS result after consent ends', (tester) async {
    final fix = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'liveStart'
          ? true
          : call.method == 'liveFix'
          ? fix.future
          : null,
    );
    var sent = 0;
    final session = ChatLiveSession(
      state: scene('chat-messages').state,
      peer: kBobId,
      allowed: () => true,
      now: () => 1000,
      failed: fail,
      publish: (point, valid) async {
        if (point != null) sent++;
        return true;
      },
    );
    session.start(15);
    await tester.pump();
    session.stop();
    fix.complete([44.0, 26.0, 6]);
    await tester.pump();
    expect(sent, 0);
    session.dispose();
  });
  for (final failure in {
    'permission': 'gpsPermission',
    'disabled': 'gpsDisabled',
  }.entries) {
    testWidgets('reject live start on ${failure.key}', (tester) async {
      final platform = tester.binding.defaultBinaryMessenger;
      final calls = <String>[], errors = <String>[];
      platform.setMockMethodCallHandler(channel, (c) async {
        calls.add(c.method);
        if (c.method == 'liveStart') throw PlatformException(code: failure.key);
        return null;
      });
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      var sent = 0;
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => 0,
        failed: errors.add,
        publish: (point, valid) async {
          sent++;
          return true;
        },
      );
      session.start(0);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(errors, [failure.value]);
      expect(calls, ['liveStart', 'liveStop']);
      expect(sent, 0);
      expect(session.active, isFalse);
      session.dispose();
    });
  }
  testWidgets('GPS jitter within accuracy retains the stationary heartbeat', (
    tester,
  ) async {
    int sends = 0, reads = 0, events = 0, now = 0;
    final platform = tester.binding.defaultBinaryMessenger;
    platform.setMockMethodCallHandler(channel, (c) async {
      if (c.method == 'liveFix') {
        reads++;
        return [44 + (reads % 2) * 0.00005, 26, 15];
      }
      return true;
    });
    final session = ChatLiveSession(
      state: scene('chat-messages').state,
      peer: kBobId,
      allowed: () => true,
      now: () => now,
      elapsedMs: () => now,
      failed: fail,
      publish: (point, valid) async {
        sends++;
        return true;
      },
    );
    addTearDown(() => platform.setMockMethodCallHandler(channel, null));
    addTearDown(session.dispose);
    session.addListener(() => events++);
    session.start(0);
    await tester.pump();
    for (var i = 0; i < 600; i++) {
      now += 1000;
      await tester.pump(const Duration(seconds: 1));
    }
    expect(reads, 121);
    expect(events, 121);
    expect(sends, 61);
    session.stop();
    await tester.pump();
  });
  testWidgets(
    'no GPS fix backs off without waking unlimited session listeners',
    (tester) async {
      int reads = 0, events = 0, now = 0;
      final platform = tester.binding.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'liveFix') {
          reads++;
          return null;
        }
        return true;
      });
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => now,
        elapsedMs: () => now,
        failed: fail,
        publish: (point, valid) async => true,
      );
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      addTearDown(session.dispose);
      session.addListener(() => events++);
      session.start(0);
      await tester.pump();
      for (var i = 0; i < 600; i++) {
        now += 1000;
        await tester.pump(const Duration(seconds: 1));
      }
      expect(reads, 62);
      expect(events, 0);
      expect(session.active, isTrue);
      expect(session.ready, isFalse);
      session.stop();
      await tester.pump();
    },
  );
  testWidgets(
    'stationary live pin refreshes and movement resumes immediately',
    (tester) async {
      final platform = tester.binding.defaultBinaryMessenger;
      var lat = 44.0;
      platform.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'liveFix' ? [lat, 26, 4] : true,
      );
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      var now = 0;
      final samples = <double?>[];
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => now,
        elapsedMs: () => now,
        failed: fail,
        publish: (point, valid) async {
          samples.add(point?.lat);
          return true;
        },
      );
      addTearDown(session.dispose);
      session.start(15);
      await tester.pump();
      for (final second in [5, 10, 15]) {
        now = 1000 * second;
        if (second == 15) lat = 44.001;
        await tester.pump(const Duration(seconds: 5));
      }
      expect(samples, [44.0, 44.0, 44.001]);
      session.stop();
      await tester.pump();
      expect(samples.last, isNull);
    },
  );
  testWidgets(
    'expiry during transport invalidates pending work and clears the pin once',
    (tester) async {
      final platform = tester.binding.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'liveFix' ? [44, 26, 4] : true,
      );
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      final delayed = Completer<bool>();
      late bool Function() permitted;
      var now = 0, stops = 0, sends = 0;
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => now,
        elapsedMs: () => now,
        failed: fail,
        publish: (point, valid) async {
          if (point == null) {
            stops++;
            return true;
          }
          sends++;
          permitted = valid;
          return delayed.future;
        },
      );
      session.start(15);
      await tester.pump();
      expect(permitted(), true);
      now = 900000;
      expect(permitted(), false);
      await tester.pump(const Duration(seconds: 1));
      expect(session.active, false);
      delayed.complete(true);
      await tester.pump(const Duration(seconds: 20));
      expect(session.ready, false);
      expect(session.latest, isNull);
      expect(sends, 1);
      expect(stops, 1);
      session.dispose();
    },
  );
  for (final reason in ['notification', 'identity', 'expiry', 'manual']) {
    testWidgets(
      'live survives pause, GPS gap and offline then stops on $reason',
      (tester) async {
        final state = scene('chat-messages').state;
        var permitted = true, now = 0, reads = 0, stops = 0;
        final samples = <double?>[];
        final platform = tester.binding.defaultBinaryMessenger;
        String? token;
        platform.setMockMethodCallHandler(channel, (c) async {
          if (c.method == 'liveStart') {
            token = c.arguments['token'];
            expectSync(c.arguments['duration'], 900000);
            return true;
          }
          expectSync(c.arguments['token'], token);
          if (c.method == 'liveStop') {
            stops++;
            return null;
          }
          expectSync(c.method, 'liveFix');
          reads++;
          return reads == 1 ? null : [44.0 + reads, 26, 4];
        });
        addTearDown(() => platform.setMockMethodCallHandler(channel, null));
        final session = ChatLiveSession(
          state: state,
          peer: kBobId,
          allowed: () => permitted,
          elapsedMs: () => now,
          now: () => now,
          failed: fail,
          publish: (point, valid) async {
            expectSync(valid(), true);
            samples.add(point?.lat);
            return samples.length != 1;
          },
        );
        session.start(15);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump(const Duration(seconds: 2));
        expect(session.active, true);
        expect(session.ready, false);
        await tester.pump(const Duration(seconds: 5));
        expect(session.ready, true);
        expect(ChatLiveSession.of(state), same(session));
        expect(samples, [46.0, 47.0]);
        switch (reason) {
          case 'notification':
            await platform.handlePlatformMessage(
              'messenger/live_events',
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('stopped', token),
              ),
              (_) {},
            );
          case 'identity':
            permitted = false;
          case 'expiry':
            now = 900001;
          default:
            session.stop();
        }
        await tester.pump(const Duration(seconds: 1));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(seconds: 15));
        expect(samples, [46.0, 47.0, null]);
        expect(stops, 1);
        expect(session.latest, isNull);
        expect(ChatLiveSession.of(state), isNull);
        session.dispose();
      },
    );
  }
  test('only valid compact coordinates become location messages', () {
    expect(ChatPoint.parse('geo:-90,180')!.message, 'geo:-90.00000,180.00000');
    expect(
      ChatPoint.parse('44.4268, 26.1025', clipboard: true)!.coordinates,
      '44.42680,26.10250',
    );
    for (final value in [
      '44,26',
      'geo:91,0',
      'geo:0,-181',
      'geo:NaN,0',
      'geo:1,2?q=other',
      'geo:1,2/http',
      'geo:1,2\nopen',
      'geo:1.2.3,1',
    ]) {
      expect(ChatPoint.parse(value), isNull);
    }
    expect(ChatPoint.checked(double.infinity, 0), isNull);
  });

  Future<void> sheet(
    WidgetTester tester,
    Future<Object?> Function(MethodCall) handler,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      handler,
    );
    await pumpScreen(
      tester,
      AttachmentSheet(
        recipient: 'Ana',
        dismiss: () {},
        pickMedia: () {},
        sendPoint: (p) => sent.add(p.message),
      ),
      theme: Brightness.light,
    );
    await tester.tap(find.text(t('sharePoint')));
    await tester.pump();
  }

  testWidgets('a single fix is previewed before explicit confirmation', (
    tester,
  ) async {
    await sheet(tester, (_) async => [44.426812, 26.10251, 8.3]);
    expect(find.text('44.42681,26.10251'), findsOneWidget);
    expect(find.text('Precizie estimată ±9 m'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.text('Trimite'));
    await tester.tap(find.text('Trimite'));
    expect(sent, ['geo:44.42681,26.10251']);
  });

  testWidgets('an unconfirmed location is cleared when the app is hidden', (
    tester,
  ) async {
    await sheet(tester, (_) async => [44.426812, 26.10251, 8.3]);
    expect(find.text('44.42681,26.10251'), findsOneWidget);
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('44.42681,26.10251'), findsNothing);
    expect(find.text(t('send')), findsNothing);
    expect(find.text(t('sharePoint')), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('dismiss stops GPS and ignores late fixes', (tester) async {
    final fix = Completer<Object?>();
    final commands = <String>[];
    await sheet(tester, (call) async {
      commands.add(call.method);
      if (call.method == 'current') return fix.future;
      return null;
    });
    await tester.tap(find.text(t('cancel')));
    fix.complete([44.0, 26.0, 10.0]);
    await tester.pump();
    expect(commands, ['current', 'cancel']);
    expect(find.text('Trimite'), findsNothing);
    expect(sent, isEmpty);
  });

  for (final e in {
    'permission': 'gpsPermission',
    'disabled': 'gpsDisabled',
    'timeout': 'gpsTimeout',
  }.entries) {
    testWidgets('GPS ${e.key} still allows pasting coordinates', (
      tester,
    ) async {
      await sheet(tester, (_) async => throw PlatformException(code: e.key));
      expect(find.text(t(e.value)), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': '44.0,26.0'} : null,
      );
      await tester.tap(find.text(t('pastePoint')));
      await tester.pump();
      expect(find.text('44.00000,26.00000'), findsOneWidget);
      expect(sent, isEmpty);
    });
  }

  testWidgets(
    'chat can confirm approximate location or choose offline without GPS',
    (tester) async {
      var reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.arguments['chatPoint'], true);
        reads++;
        return [45.0, 26.0, 1800.0];
      });
      for (final manual in [true, false]) {
        await pumpScreen(
          tester,
          AttachmentSheet(
            key: ValueKey(manual),
            locationOnly: true,
            recipient: 'Ana',
            dismiss: () {},
            pickMedia: () {},
            sendPoint: (p) => sent.add(p.message),
          ),
          theme: Brightness.light,
        );
        await tester.tap(
          find.text(manual ? 'Alege pe hartă' : t('currentPoint')),
        );
        await tester.pumpAndSettle();
        if (manual) {
          expect(find.text(t('send')), findsNothing);
          expect(reads, 0);
          await tester.tap(find.byKey(const ValueKey('chat-pin-map')));
          await tester.pumpAndSettle();
        } else {
          expect(find.text('Precizie estimată ±1800 m'), findsOneWidget);
          expect(reads, 1);
        }
        expect(sent, isEmpty);
        await tester.tap(find.text(t('send')));
        await tester.pump();
        expect(
          sent.single,
          manual ? 'geo:45.90000,24.95000' : 'geo:45.00000,26.00000',
        );
        sent.clear();
      }
    },
  );
  testWidgets('map distance is local and disappears after sharing stops', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final message = sc.state
        .msgs(sc.id!)!
        .lastWhere((m) => m.att == null && m.text != null);
    message.text = 'geo:44.00100,26.00000';
    message['pointFix'] = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'liveStart' ? true : [44.0, 26.0, 6],
    );
    final session = ChatLiveSession(
      state: sc.state,
      peer: 'other',
      allowed: () => true,
      now: () => 1000,
      failed: fail,
      publish: (_, _) async => true,
    );
    addTearDown(session.dispose);
    session.start(15);
    await tester.pump();
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.light,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final distance = find.text(t('friendDistance', {'distance': '111 m'}));
    expect(distance, findsOneWidget);
    session.stop();
    await tester.pumpAndSettle();
    expect(distance, findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  for (final fix in [0, 12]) {
    testWidgets(
      'static map header and three actions without radar for fix $fix',
      (tester) async {
        final sc = scene('chat-messages');
        final message = sc.state
            .msgs(sc.id!)!
            .lastWhere((m) => m.att == null && m.text != null);
        message.text = 'geo:44.42680,26.10250';
        message['pointFix'] = fix;
        await pumpScreen(
          tester,
          ChatView(id: sc.id!, state: sc.state, live: false),
          theme: Brightness.dark,
          scene: sc,
        );
        await tester.pumpAndSettle();
        final title = find.text(t(fix == 0 ? 'pinnedPoint' : 'currentPoint'));
        expect(title, findsOneWidget);
        expect(
          tester.getBottomLeft(title).dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(const ValueKey('location-preview')))
                .dy,
          ),
        );
        expect(find.text('±12 m'), fix == 0 ? findsNothing : findsOneWidget);
        expect(find.bySemanticsLabel(t('radar')), findsNothing);
        expect(find.byKey(const ValueKey('location-radar')), findsNothing);
        expect(
          find.descendant(
            of: find.byType(LocationBubble),
            matching: find.byType(RIconBtn),
          ),
          findsNWidgets(3),
        );
        for (final action in ['openMap', 'openMapApp', 'copyPoint']) {
          expect(find.bySemanticsLabel(t(action)), findsOneWidget);
        }
      },
    );
  }
  testWidgets('chat renders a map action and opens the attachment menu', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final message = sc.state
        .msgs(sc.id!)!
        .lastWhere((m) => m.att == null && m.text != null);
    message.text = 'geo:44.42680,26.10250';
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.bySemanticsLabel(t('openMap')), findsOneWidget);
    expect(find.text('openstreetmap.org'), findsNothing);
    expect(find.byKey(const ValueKey('expand-live-map')), findsNothing);
    expect(find.byKey(const ValueKey('location-radar')), findsNothing);
    expect(find.bySemanticsLabel(t('copyPoint')), findsOneWidget);
    expect(find.bySemanticsLabel(t('openMapApp')), findsOneWidget);
    expect(find.text('44.42680,26.10250'), findsOneWidget);
    expect(
      ChatPoint.checked(44.4268, 26.1025)!.appLink.toString(),
      'geo:44.42680,26.10250?q=44.42680,26.10250',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LocationBubble>(find.byType(LocationBubble))
          .point
          .mapLink
          .toString(),
      'https://www.openstreetmap.org/?mlat=44.42680&mlon=26.10250',
    );
    final map = find.byKey(const ValueKey('location-preview'));
    final marker = find.byKey(const ValueKey('location-beacon'));
    final before = tester.getSize(map);
    Future<void> checkPulse() async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final painter = tester.widget<CustomPaint>(marker).painter!;
      var frames = 0;
      void count() {
        frames++;
      }

      painter.addListener(count);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      expect(frames, greaterThanOrEqualTo(2));
      expect(tester.getCenter(marker), tester.getCenter(map));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pumpAndSettle();
      frames = 0;
      await tester.pump(const Duration(milliseconds: 250));
      expect(frames, 0);
      painter.removeListener(count);
    }

    await checkPulse();
    await tester.ensureVisible(map);
    await tester.tap(map);
    await tester.pumpAndSettle();
    expect(tester.getSize(map).height, greaterThan(before.height));
    final square = tester.getSize(
      find.byKey(const ValueKey('location-preview')),
    );
    expect(square.width, square.height);
    await checkPulse();
    expect(square.width, greaterThan(100));
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    await tester.pumpAndSettle();
    expect(find.text(t('attach')), findsOneWidget);
    await tester.tap(find.text(t('location')).last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AttachmentSheet),
        matching: find.text(t('currentPoint')),
      ),
      findsOneWidget,
    );
    expect(find.text(t('pasteCoords')), findsNothing);
    await tester.tap(
      find.byWidgetPredicate((w) => w is RIconBtn && w.label == t('cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AttachmentSheet), findsNothing);
  });

  for (final theme in Brightness.values) {
    testWidgets('compact menu with all direct actions ${theme.name}', (
      tester,
    ) async {
      final sc = scene('chat-empty');
      await pumpScreen(
        tester,
        Stack(
          fit: StackFit.expand,
          children: [
            ChatView(id: sc.id!, state: sc.state, live: false),
            AttachmentSheet(
              recipient: 'Ana',
              dismiss: () {},
              pickMedia: () {},
              pickDocument: () {},
              pickTiny: () {},
              sendPoint: (_) {},
            ),
          ],
        ),
        scene: sc,
        theme: theme,
      );
      expect(tester.takeException(), isNull);
      await expectGolden(tester, 'messenger', 'attachments', theme);
      expect(tester.getSize(find.text(t('sharePoint'))).height, lessThan(48));
    });
  }
}
