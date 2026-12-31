import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:ripplo/core/group_media.dart';
import 'support/fixtures.dart' show fixturePng;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/core/call_archive.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'core_msgs_test.dart' hide main;

class GroupTestAudio implements CallAudio {
  bool started = false;
  late void Function(List<Uint8List>) capture;
  final played = <int>[];
  @override
  Future<void> start(void Function(List<Uint8List>) callback) async {
    started = true;
    capture = callback;
  }

  void say(int value) => capture([
    Uint8List.fromList([value, 1, 2]),
  ]);
  @override
  void play(List<Uint8List> frames) => played.add(frames.first.first);
  @override
  void stop() {}
  @override
  Future<void> fallback() async {}
  @override
  void setMuted(bool muted) {}
  @override
  Map<String, Object?> stats() => {'mic': 1, 'out': 1, 'recv': played.length};
}

class SlowMesh extends FakeMesh {
  String? slow;
  int delayed = 0;
  @override
  Future<void> sendApp(String node, Uint8List payload) async {
    if (node == slow) {
      delayed++;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    await super.sendApp(node, payload);
  }
}

void main() {
  test('223 suppress isolated impulses and steady noise per speaker', () {
    final a = VoiceGate(), b = VoiceGate();
    final loud = Int16List.fromList(List.filled(960, 1200));
    expect(a.active(loud), isFalse);
    expect(a.active(loud), isTrue);
    expect(b.active(loud), isFalse);
    for (var n = 0; n < 120; n++) {
      a.active(loud);
    }
    expect(a.active(loud), isFalse);
    expect(a.active(Int16List(960)), isFalse);
  });
  test('222 local voice level ignores silence and detects sustained audio', () {
    expect(groupVoiceActivity(Int16List(960)), isFalse);
    expect(groupVoiceActivity(Int16List.fromList(List.filled(960, -900))), isTrue);
    expect(groupVoiceActivity(Int16List(0)), isFalse);
  });
  test('222 warm Tor fallback and adaptive XFTP polling', () {
    for (final mobile in [true, false]) {
      expect(reserveDelayMs(mobile: mobile, hot: true),
          lessThan(reserveDelayMs(mobile: mobile, hot: false)));
    }
    for (final power in [true, false]) {
      for (final call in [true, false]) {
        for (final queued in [true, false]) {
          for (final mobile in [true, false]) {
            expect(XftpTransfers.pollingLimit(conserve: power, call: call,
                mobile: mobile, queued: queued),
                power || call ? 1 : mobile || queued ? 2 : 3);
          }
        }
      }
    }
  });
  test('221 group camera budget protects voice without slowing healthy peers', () {
    int gap({bool conserve = false, bool complete = true, int peers = 2,
        bool slow = false}) => groupCaptureInterval(conserve: conserve,
        complete: complete, peers: peers, allSlow: slow);
    expect(gap(), 100);
    expect(groupCaptureInterval(conserve: false, complete: true, peers: 2,
        allSlow: false, fastLocal: true), 80);
    expect(groupCaptureInterval(conserve: true, complete: true, peers: 2,
        allSlow: false, fastLocal: true), 330);
    expect(gap(peers: 3), 200);
    expect(gap(conserve: true), 330);
    expect(gap(complete: false), 330);
    expect(gap(slow: true), 330);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test('regression 137 audio isolation', () async {
    var denied = true;
    const size = 3;
    nodes.clear();
    final users = <User>[];
    final voices = <GroupTestAudio>[];
    for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
      final mesh = SlowMesh();
      final voice = GroupTestAudio();
      voices.add(voice);
      final core = Core(
        mesh: mesh,
        raw: MemoryRawStore(),
        timing: timing,
        notifier: (_) {},
        audio: CoreAudio(
          supported: () => true,
          ensureMic: () async {
            if (denied) throw StateError('permission');
          },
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
    final [a, _, _] = users.take(3).toList();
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

    await x.start(team.id, ids, false);
    expect(rooms.every((room) => !room.busy), isTrue);
    expect(voices.every((voice) => !voice.started), isTrue);
    denied = false;
    await x.start(team.id, ids, false);
    await waitFor(() => y.incoming && z.incoming);

    await y.accept();
    await z.accept();
    await waitFor(() => rooms.every((r) => r.live), 5000);
    for (final slow in [false, true]) {
      final mesh = a.mesh as SlowMesh;
      mesh.slow = slow ? users[2].mesh.node : null;
      voices[1].played.clear();
      for (int i = 1; i <= 10; i++) {
        voices[0].say(i);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));

      if (slow) expect(mesh.delayed, greaterThan(0));
      expect(voices[1].played, List.generate(10, (i) => i + 1));
    }
    y.leave();
    final saved = users[1].core.state.msgs(team.id)!
        .map((msg) => msg['callRecord']).whereType<Map>().last;
    expect(saved['group'], true);
    expect(saved['quality'], containsPair('audioPeers', 1));
    expect((saved['quality'] as Map).values, everyElement(isA<int>()));
  });

  test('one decline preserves the other group invitation', () async {
    const size = 3;
    nodes.clear();
    final users = <User>[];
    final voices = <GroupTestAudio>[];
    for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
      final mesh = FakeMesh();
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
    final [a, _, _] = users.take(3).toList();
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

    await x.start(team.id, ids, false);
    await waitFor(() => y.incoming && z.incoming);
    z.leave();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(y.incoming, isTrue);
    await y.accept();
    await waitFor(() => x.live && y.live, 5000);
    expect(voices[2].started, isFalse);
    x.leave();
    x.leave();
    List<Map> records() => a.core.state
        .msgs(team.id)!
        .map((m) => m['callRecord'])
        .whereType<Map>()
        .toList();
    expect(records().single, containsPair('reason', 'ended'));
    expect(records().single['video'], false);
    await waitFor(() => !y.busy);
    await x.start(team.id, ids, true);
    await waitFor(() => y.incoming && z.incoming);
    x.leave();
    expect(records(), hasLength(2));
    expect(records().last, {
      'group': true,
      'participants': [a.id, ...ids],
      'dir': 'out',
      'reason': 'cancelled',
      'ms': 0,
      'video': true,
    });
  });

  for (final offlineFirst in [false, true]) {
    test(
      'early guest decline applies only to its matching invitation (offline first: $offlineFirst)',
      () async {
        const size = 3;
        nodes.clear();
        final users = <User>[];
        final voices = <GroupTestAudio>[];
        for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
          final mesh = FakeMesh();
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
        final [_, y, _] = rooms.take(3).toList();

        await waitFor(
          () => users.every(
            (u) => users.every(
              (v) => u == v || u.core.groupCalls.eligible(team.id, v.id),
            ),
          ),
        );

        final msg = {
          'g': team.id,
          'id': '0123456789abcdef',
          'ts': DateTime.now().millisecondsSinceEpoch,
          'members': [a.id, b.id, c.id],
          'video': false,
        };
        if (!offlineFirst) y.signal(c.id, {...msg, 'a': 'leave'});
        b.mesh.neighbors.remove(c.mesh.node);
        b.mesh.emit('neighbor', {
          'node': c.mesh.node,
          'up': false,
          'medium': 'lan',
        });
        await waitFor(() => !y.eligible(team.id, c.id));
        if (offlineFirst) y.signal(c.id, {...msg, 'a': 'leave'});
        // A decline from a different session cannot make an unavailable guest eligible.
        y.signal(a.id, {...msg, 'a': 'invite', 'id': '0123456789abcded'});
        expect(y.incoming, isFalse);
        y.signal(a.id, {...msg, 'a': 'invite'});
        expect(y.participants, unorderedEquals([a.id, b.id]));
        await y.accept();
        y.signal(a.id, {
          ...msg,
          'a': 'join',
          'key': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        });
        expect(y.live, isTrue);
        y.leave();
        connect(b.mesh, c.mesh);
        await waitFor(() => y.eligible(team.id, c.id));
        y.signal(a.id, {...msg, 'a': 'invite', 'id': '0123456789abcded'});
        expect(y.participants, contains(c.id));
        y.leave();
      },
    );

    test(
      'group leave before invite and expired retry cannot ring (offline first: $offlineFirst)',
      () async {
        const size = 3;
        nodes.clear();
        final users = <User>[];
        final voices = <GroupTestAudio>[];
        for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
          final mesh = FakeMesh();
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
        final [_, y, _] = rooms.take(3).toList();

        await waitFor(
          () => users.every(
            (u) => users.every(
              (v) => u == v || u.core.groupCalls.eligible(team.id, v.id),
            ),
          ),
        );

        final msg = {
          'g': team.id,
          'id': '0123456789abcdef',
          'ts': DateTime.now().millisecondsSinceEpoch,
          'members': [a.id, b.id, c.id],
          'video': false,
        };
        if (offlineFirst) {
          b.mesh.neighbors.remove(a.mesh.node);
          b.mesh.emit('neighbor', {
            'node': a.mesh.node,
            'up': false,
            'medium': 'lan',
          });
          await waitFor(() => !y.eligible(team.id, a.id));
        }
        y.signal(a.id, {...msg, 'a': 'leave'});
        if (offlineFirst) {
          connect(b.mesh, a.mesh);
          await waitFor(() => y.eligible(team.id, a.id));
        }
        y.signal(a.id, {...msg, 'a': 'invite'});

        expect(y.incoming, false);
        final other = {...msg, 'id': '0123456789abcdee', 'a': 'invite'};
        y.signal(a.id, {
          ...other,
          'ts': DateTime.now().millisecondsSinceEpoch - 41000,
        });
        expect(y.incoming, false);
        y.signal(a.id, other);
        expect(y.incoming, true);
        y.leave();
      },
    );
  }
  test('overlap and expiry', () async {
    const size = 3;
    nodes.clear();
    final users = <User>[];
    final voices = <GroupTestAudio>[];
    for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
      final mesh = FakeMesh();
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
    final [_, y, _] = rooms.take(3).toList();

    await waitFor(
      () => users.every(
        (u) => users.every(
          (v) => u == v || u.core.groupCalls.eligible(team.id, v.id),
        ),
      ),
    );

    final msg = {
      'g': team.id,
      'id': '0123456789abcdef',
      'ts': DateTime.now().millisecondsSinceEpoch,
      'members': [a.id, b.id, c.id],
      'video': false,
    };

    y.signal(a.id, {...msg, 'a': 'invite'});
    expect(y.incoming, true);
    final second = {...msg, 'id': '0123456789abcdee'};
    y.signal(a.id, {...second, 'a': 'leave'});
    y.leave();
    y.signal(a.id, {...second, 'a': 'invite'});
    expect(y.incoming, false);
    final late = {
      ...msg,
      'id': '0123456789abcded',
      'a': 'invite',
      'ts': DateTime.now().millisecondsSinceEpoch - 39500,
    };
    y.signal(a.id, late);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(y.incoming, false);
    await y.accept();
    expect(voices[1].started, false);
    y.leave();
  });
  late Directory dir;
  late CallArchive store;
  late int clock;
  setUp(() async {
    nodes.clear();
    clock = 1234;
    dir = await Directory.systemTemp.createTemp('group-test');
    store = CallArchive(dir, Vault(List.filled(32, 2)), clock: () => clock);
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'authenticated segments expire, reject modification and exclude unfinished files',
    () async {
      final w = await store.begin('private team', 7);
      w.add(0, false, Uint8List.fromList(List.filled(60, 77)));
      expect(await store.list(), isEmpty);
      await w.finish();
      final file = dir.listSync().single as File;
      final bytes = await file.readAsBytes();
      expect(String.fromCharCodes(bytes), isNot(contains('private team')));
      expect(String.fromCharCodes(bytes), isNot(contains('M' * 60)));
      final f = await store.play(w.id).single;
      expect(f.bytes, List.filled(60, 77));
      bytes[bytes.length - 1] ^= 1;
      await file.writeAsBytes(bytes);
      await expectLater(store.play(w.id).toList(), throwsA(anything));
      clock += const Duration(days: 7).inMilliseconds;
      expect(await store.list(), isEmpty);
      expect(file.existsSync(), false);
    },
  );
  for (final days in CallArchive.days) {
    test(
      'retention $days, explicit deletion and refusal of wrong keys',
      () async {
        final w = await store.begin('team', days);
        w.add(1, true, Uint8List.fromList([0, 255, 216, 255, 217]));
        await w.finish();
        final info = (await store.list()).single;
        expect(info.expires - clock, Duration(days: days).inMilliseconds);
        final other = CallArchive(dir, Vault(List.filled(32, 7)));
        await expectLater(other.play(info.id).toList(), throwsA(anything));
        await store.delete(info.id);
        expect(await store.list(), isEmpty);
      },
    );
  }
  test(
    'unreadable header does not block other files or their expiry',
    () async {
      final broken = File('${dir.path}/${'f' * 32}.rec');
      await broken.writeAsBytes([1, 2]);
      final w = await store.begin('team', 1);
      w.add(0, false, Uint8List.fromList([1, 2, 3]));
      await w.finish();
      final errors = <Object>[];
      expect((await store.list(onUnreadable: errors.add)).single.id, w.id);
      expect(errors.single, isFormatException);
      clock += 86400000;
      expect(await store.list(onUnreadable: errors.add), isEmpty);
      expect(dir.listSync().single.path, broken.path);
    },
  );
  for (final (size, outage) in [(3, false), (4, false), (3, true)]) {
    for (final video in [false, true]) {
      test(
        '$size engines, media, consent, refusal, revocation and departure video=$video outage=$outage',
        () async {
          final users = <User>[];
          final voices = <GroupTestAudio>[];
          for (final name in ['Ana', 'Dan', 'Ion', 'Mara'].take(size)) {
            final mesh = FakeMesh();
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
          await waitFor(
            () => users.every((u) => u.core.chatOf(team.id) != null),
          );
          final rooms = users.map((u) => u.core.groupCalls).toList();
          final [x, y, z] = rooms.take(3).toList();
          x.archive = store;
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
          messenger.setMockMethodCallHandler(GroupPlayout.channel, (
            call,
          ) async {
            switch (call.method) {
              case 'permission':
                return true;
              case 'groupCamera':
                starts++;
                return true;
              case 'groupImage':
                return jpeg;
              case 'groupCameraOff':
                return null;
              default:
                throw StateError(call.method);
            }
          });
          addTearDown(
            () =>
                messenger.setMockMethodCallHandler(GroupPlayout.channel, null),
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
          if (size == 4) await rooms.last.accept();
          await waitFor(() => rooms.every((r) => r.live), 5000);
          if (outage) {
            c.mesh.offline = true;
            c.mesh.neighbors.clear();
            for (final u in [a, b]) {
              u.mesh.neighbors.remove(c.mesh.node);
              u.mesh.emit('neighbor', {
                'node': c.mesh.node,
                'up': false,
                'medium': 'lan',
              });
            }
            await waitFor(
              () => x.participants.length == 2 && y.participants.length == 2,
              19000,
            );
            expect(x.live && y.live, true);
            voices[0].say(6);
            await waitFor(() => voices[1].played.contains(6), 2500);
            if (video) await waitFor(() => y.image(a.id) != null, 2500);
            x.leave();
            await waitFor(() => !y.busy);
            return;
          }
          if (video) {
            await waitFor(() => y.image(a.id) != null && z.image(a.id) != null);
            expect(y.image(a.id), jpeg);
            expect(z.image(a.id), jpeg);
            expect(starts, 1);
            expect(y.cameraOn || z.cameraOn, false);
          }
          x.mute();
          voices[0].say(42);
          await pause(40);
          expect(voices[1].played, isNot(contains(42)));
          x.mute();
          voices[0].say(9);
          await waitFor(
            () => voices[1].played.contains(9) && voices[2].played.contains(9),
          );
          x.requestRecording(7);
          await waitFor(() => rooms.skip(1).every((r) => r.requested));
          y.agree();
          await pause(40);
          expect(x.recording, false);
          z.stopRecording();
          await waitFor(() => rooms.every((r) => !r.requested));
          expect(dir.listSync(), isEmpty);
          x.requestRecording(1);
          await waitFor(() => rooms.skip(1).every((r) => r.requested));
          y.agree();
          z.agree();
          if (size == 4) {
            await pause(60);
            expect(x.recording, false);
            rooms.last.agree();
          }
          await waitFor(() => x.manualRecordingRequest != null);
          final old = x.manualRecordingRequest!;
          await pause(100);
          expect(rooms.every((r) => !r.recording), isTrue);
          expect(dir.listSync(), isEmpty);
          expect(y.manualRecordingRequest, isNull);
          await y.startRecording(old);
          expect(y.recording, isFalse);
          y.stopRecording();
          await waitFor(() => rooms.every((r) => !r.requested));
          await x.startRecording(old);
          expect(dir.listSync(), isEmpty);
          x.requestRecording(1);
          await waitFor(() => rooms.skip(1).every((r) => r.requested));
          for (final peer in rooms.skip(1)) {
            peer.agree();
          }
          await waitFor(() => x.manualRecordingRequest != null);
          await x.startRecording(old);
          expect(dir.listSync(), isEmpty);
          final token = x.manualRecordingRequest!;
          await Future.wait([x.startRecording(token), x.startRecording(token)]);
          await waitFor(() => rooms.every((r) => r.recording));
          voices[1].say(8);
          await waitFor(() => voices[0].played.contains(8));
          if (video) await pause(430);
          y.stopRecording();
          await waitFor(() => !x.recording && !z.requested);
          await waitFor(
            () => dir.listSync().any((f) => f.path.endsWith('.rec')),
          );
          final info = (await store.list()).single;
          expect(info.expires - clock, 86400000);
          final frames = await store.play(info.id).toList();
          expect(frames.where((f) => !f.video).single.source, 1);
          expect(frames.any((f) => f.video && f.source == 0), video);
          if (video) {
            expect(frames.firstWhere((f) => f.video).bytes, jpeg);
            await x.camera();
            await waitFor(() => y.image(a.id) == null);
          }
          y.stepOut();
          expect(y.away,isTrue);
          expect(y.muted,isTrue);
          voices[1].say(97);
          await pause(80);
          expect(voices[0].played, isNot(contains(97)));
          y.rejoin();
          expect(y.away,isFalse);
          expect(y.muted,isTrue);
          y.mute();
          if (size == 4) {
            rooms.last.leave();
            await waitFor(
              () => x.participants.length == 3 && y.participants.length == 3,
            );
            expect(x.canRequest, false);
          }
          x.removeParticipant(c.id);
          await waitFor(() => !z.busy);
          await waitFor(
            () => x.participants.length == 2 && y.participants.length == 2,
          );
          expect(x.live, true);
          voices[0].say(6);
          await waitFor(() => voices[1].played.contains(6));
          expect(voices[2].played, isNot(contains(6)));
          x.leave();
          await waitFor(() => !y.busy);
        },
      );
    }
  }
}
