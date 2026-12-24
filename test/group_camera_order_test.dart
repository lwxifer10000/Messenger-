import 'dart:async';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:ripplo/core/group_media.dart';
import 'support/fixtures.dart' show fixturePng;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'core_msgs_test.dart' hide main;
import 'group_calls_test.dart' show GroupTestAudio;

class HoldMesh extends FakeMesh {
  String? target, dropMediaFor;
  int dropped = 0;
  int delay = 0, forwarded = 0;
  String? slow;
  bool done = false;

  final delayed = <Uint8List>[];
  Future<void> replay(String node) async {
    for (final frame in delayed.toList()) {
      await super.sendApp(node, frame);
    }
  }

  Uint8List? held, latest;
  @override
  Future<void> sendApp(String node, Uint8List payload) async {
    if (node == slow && payload.isNotEmpty && payload.first == 7) {
      unawaited(
        Future<void>.delayed(Duration(milliseconds: delay), () async {
          if (!done) {
            forwarded++;
            await super.sendApp(node, payload);
          }
        }),
      );
      return;
    }
    if (node == dropMediaFor && payload.isNotEmpty && payload.first == 7) {
      if (delayed.length < 30) delayed.add(payload);
      dropped++;
      return;
    }
    if (node == target && payload.length > 500) {
      latest = payload;
      held ??= payload;
      return;
    }
    await super.sendApp(node, payload);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final scenario in [
    'late',
    'failure',
    'loss',
    'empty',
    'invalid',
    'videoLoss',
    'completeGap',
    'partialGap',
    'oldBurst',
    'sustainedLag',
    'roundTripLag',
    'resumeAfterGap',
    'start',
    'stop',
  ]) {
    final fault = !['late', 'loss'].contains(scenario);
    test(
      fault
          ? 'camera failure clears all last frames ($scenario)'
          : scenario == 'loss'
          ? 'group camera off recovers after a dropped stop signal'
          : 'late group frame cannot undo camera off',
      () async {
        const video = true, size = 3;
        nodes.clear();
        var failCamera = false;
        final users = <User>[];
        final voices = <GroupTestAudio>[];
        for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
          final mesh = HoldMesh();
          final voice = GroupTestAudio();
          voices.add(voice);
          final core = Core(
            mesh: mesh,
            raw: MemoryRawStore(),
            timing: timing,
            notifier: (_) {},
            audio: CoreAudio(
              supported: () => true,
              ensureMic: () async {},
              create: () async => voice,
            ),
          );
          await core.init();
          await core.createProfile(name);
          users.add(User(mesh, core, core.me.id, core.myInviteLink()));
          addTearDown(core.close);
        }
        for (int i = 0; i < size; i++) {
          for (final v in users.skip(i + 1)) {
            final u = users[i];
            await u.core.addContactFromLink(v.link);
            await unlock(u, v);
            connect(u.mesh, v.mesh);
          }
        }
        final [a, b, c] = users.take(3).toList();
        final ids = users.skip(1).map((u) => u.id).toList();
        final team = await a.core.createGroup('Team', ids);
        await waitFor(() => users.every((u) => u.core.chatOf(team.id) != null));
        final rooms = users.map((u) => u.core.groupCalls).toList();
        final [x, y, z] = rooms.take(3).toList();
        await waitFor(
          () => users.every(
            (u) => users.every(
              (v) => u == v || u.core.groupCalls.eligible(team.id, v.id),
            ),
          ),
        );
        final jpeg = Uint8List.fromList([
          0,
          ...img.encodeJpg(img.decodePng(fixturePng(160, 120))!),
        ]);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var starts = 0;
        messenger.setMockMethodCallHandler(GroupPlayout.channel, (call) async {
          switch (call.method) {
            case 'permission':
              return true;
            case 'groupCamera':
              starts++;
              if (scenario == 'start' && starts == 2) {
                await pause(9000);
              }
              return true;
            case 'groupImage':
              if (failCamera && scenario == 'empty') return null;
              if (failCamera && scenario == 'invalid') return Uint8List(20);
              if (failCamera) throw PlatformException(code: 'camera');
              return jpeg;
            case 'groupCameraOff':
              if (scenario == 'stop' && failCamera) {
                await pause(9000);
              }
              return null;
            default:
              throw StateError(call.method);
          }
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(GroupPlayout.channel, null),
        );
        a.state.settings['relayOnly'] = true;
        expect(x.eligible(team.id, b.id), isFalse);
        await expectLater(x.start(team.id, ids, video), throwsA(anything));
        a.state.settings['relayOnly'] = false;
        await x.start(team.id, ids, video);
        await waitFor(() => rooms.skip(1).every((r) => r.incoming));
        await y.accept();
        expect(x.live, false);
        await z.accept();

        await waitFor(() => rooms.every((r) => r.live), 5000);

        await waitFor(() => y.image(a.id) != null && z.image(a.id) != null);
        final link = a.mesh as HoldMesh;
        final gap = scenario == 'resumeAfterGap';
        if (scenario == 'sustainedLag' || scenario == 'roundTripLag' || gap) {
          if (gap) {
            final other = b.mesh as HoldMesh;
            link.dropMediaFor = b.mesh.node;
            other.dropMediaFor = a.mesh.node;
            await pause(6500);
            link.dropMediaFor = other.dropMediaFor = null;
          }
          addTearDown(() {
            link.done = true;
          });
          link.slow = b.mesh.node;
          link.delay = 3100;
          if (scenario == 'roundTripLag' || gap) {
            final other = b.mesh as HoldMesh;
            addTearDown(() {
              other.done = true;
            });
            other.slow = a.mesh.node;
            other.delay = link.delay = 5100;
          }
          await pause(scenario == 'roundTripLag' || gap ? 16400 : 14400);
          expect(link.forwarded, greaterThan(0));
          expect(y.participants.contains(a.id), true);
          expect(y.image(a.id), isNotNull);
          x.leave();
          return;
        }
        if (scenario == 'oldBurst') {
          link.dropMediaFor = b.mesh.node;
          await pause(3000);
          final old = link.delayed.length;
          expect(old, greaterThan(1));
          await waitFor(() => y.image(a.id) == null, 10500);
          expect(z.image(a.id), isNotNull);
          link.delayed.length = old;
          await link.replay(b.mesh.node);
          await pause(300);
          expect(y.image(a.id), isNull);
          link.dropMediaFor = null;
          await waitFor(() => y.image(a.id) != null, 4500);
          x.leave();
          return;
        }
        if (['videoLoss', 'completeGap', 'partialGap'].contains(scenario)) {
          link.target = b.mesh.node;
          await waitFor(() => link.held != null);
          if (scenario == 'partialGap') {
            await pause(2400);
            link.held = link.latest;
            link.dropMediaFor = b.mesh.node;
          }
          if (scenario == 'completeGap') link.dropMediaFor = b.mesh.node;
          await waitFor(() => y.image(a.id) == null, 10500);
          link.dropMediaFor = null;
          expect(z.image(a.id), isNotNull);
          expect(y.live, true);
          final held = link.held!;
          link.target = null;
          await link.sendApp(b.mesh.node, held);
          link.target = b.mesh.node;
          await pause(250);
          expect(y.image(a.id), isNull);
          link.target = null;
          await waitFor(() => y.image(a.id) != null, 4500);
          x.leave();
          return;
        }
        if (scenario == 'start' || scenario == 'stop') {
          if (scenario == 'start') {
            await x.camera();
            await x.camera();
          } else {
            failCamera = true;
          }
          await waitFor(() => x.problem == 'gcCameraError', 6000);
          expect(x.cameraOn, false);
          failCamera = false;
          await x.camera();
          await waitFor(() => x.cameraOn && y.image(a.id) != null);
          x.leave();
          return;
        }
        if (fault) {
          failCamera = true;
          await waitFor(() => x.problem == 'gcCameraError', 6500);
          await pause(450);

          expect(y.image(a.id), isNull);
        } else if (scenario == 'loss') {
          link.dropMediaFor = b.mesh.node;
          await x.camera();
          await waitFor(() => z.image(a.id) == null && link.dropped > 0);
          expect(y.image(a.id), isNotNull);
          link.dropMediaFor = null;
          await waitFor(() => y.image(a.id) == null, 5500);
        } else {
          link.target = b.mesh.node;
          await waitFor(() => link.held != null);
          await x.camera();
          await waitFor(() => y.image(a.id) == null && z.image(a.id) == null);
          link.target = null;
          await link.sendApp(b.mesh.node, link.held!);
          await pause(500);

          expect(y.image(a.id), isNull);
        }
        expect(starts, 1);
        expect(x.cameraOn, isFalse);
        expect(x.image(a.id), isNull);
        expect(z.image(a.id), isNull);
        expect(rooms.every((room) => room.live), isTrue);
        x.leave();
      },
    );
  }
}
