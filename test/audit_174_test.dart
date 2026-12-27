import 'package:ripplo/ui/components/offline_atlas.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/direct_call.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_live_session.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';
import 'views/people_view_golden_test.dart' show peopleScreen;

class Batch extends PrivateRoutes {
  int reads = 0;
  bool repeat = false;
  @override
  List<PrivateRoute> get routes => [PrivateRoute.nostr];
  @override
  bool sameMailbox(PrivateRoutes other) => identical(this, other);
  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async => action == 'read'
      ? {
          'page': ++reads,
          'packets': [
            for (var i = 0; i < 8; i++) base64Encode([repeat ? 1 : reads, i]),
          ],
        }
      : {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('equal map fit skips repaint at unchanged coordinates', (
    tester,
  ) async {
    final atlas = OfflineAtlas();
    final sc = scene('chat-messages');
    await pumpScreen(
      tester,
      Builder(
        builder: (context) {
          AtlasPainter painter() => AtlasPainter(
            atlas,
            AtlasCamera.fit([const Offset(.4, .4)]),
            const [],
            null,
            null,
            null,
            context.rc,
          );
          expect(painter().shouldRepaint(painter()), isFalse);
          return const SizedBox.shrink();
        },
      ),
      theme: Brightness.dark,
      scene: sc,
    );
  });
  testWidgets('no premature ACK on duplicate', (t) async {
    const ch = MethodChannel('audit/direct');
    final gate = Completer<bool>();
    final sent = <Uint8List>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      ch,
      (c) async => c.method == 'signal' ? await gate.future : true,
    );
    final b = DirectCall(
      config: const DirectConfig(lan: true),
      token: 'test',
      caller: false,
      send: (p) async {
        sent.add(p);
        return true;
      },
      event: (_, _) {},
      channel: ch,
    );
    await b.start();
    final packet = DirectPacket(1, 1, 71, [
      Uint8List.fromList([1, 2, 3]),
    ]).encode();
    expect(b.receive(1, packet), isTrue);
    await t.pump(const Duration(milliseconds: 170));
    expect(sent, isEmpty);
    b.receive(2, packet);
    expect(sent, isEmpty);
    expect(gate.isCompleted, isFalse);
    gate.complete(false);
    await t.pump();
    expect(b.closed, isTrue);
    b.close();
  });
  test('full Nostr background batches drain within a bound', () async {
    final b = Batch();
    expect(b.beginPoll(true), isTrue);
    var n = 0;
    await b.read(PrivateRoute.nostr, () => true, (bytes) async {
      n++;
      return true;
    });
    b.endPoll(true);
    expect(n, 40);
    expect(b.reads, 5);
    expect(b.beginPoll(true), isFalse);
    final schedule = NostrInboxSchedule()
      ..complete(0, background: true, active: true);
    expect(schedule.ready(59999), isFalse);
    expect(schedule.ready(60000), isTrue);
    b.close();
  });
  test('repeated Nostr batch stops without double delivery', () async {
    final b = Batch()..repeat = true;
    var n = 0;
    await b.read(PrivateRoute.nostr, () => true, (bytes) async {
      n++;
      return true;
    });
    expect(n, 8);
    expect(b.reads, 2);
    b.close();
  });
  testWidgets('radar clears distance after local fix goes missing', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    sc.state.contact(kBobId)!['ik'] = 'test';
    sc.state.livePositions.receive(kBobId, 'test', {
      'ts': sc.nowMs,
      'lat': 44.001,
      'lon': 26,
      'accuracy': 3,
    }, sc.nowMs);
    const channel = MethodChannel('messenger/chat_location');
    var reads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      if (c.method == 'liveFix') return ++reads == 1 ? [44, 26, 4] : null;
      if (c.method == 'liveHealth') return 'running';
      return true;
    });
    final session = ChatLiveSession(
      state: sc.state,
      peer: kBobId,
      allowed: () => true,
      now: () => sc.nowMs,
      publish: (p, valid) async => valid(),
      failed: fail,
    );
    addTearDown(() {
      session.dispose();
      sc.state.livePositions.clear();
    });
    session.start(30);
    await tester.pump();
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.byKey(const ValueKey('people.radar')));
    await tester.pumpAndSettle();
    final distance = find.text(t('friendDistance', {'distance': '111 m'}));
    expect(distance, findsOneWidget);
    for (int i = 0; i < 16; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(session.latest, isNull);
    expect(distance, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
