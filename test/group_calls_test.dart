import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/core/call_archive.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'core_msgs_test.dart' hide main;

class _Audio implements CallAudio {
  late void Function(List<Uint8List>) capture;
  final played = <int>[];
  @override
  Future<void> start(void Function(List<Uint8List>) callback) async =>
      capture = callback;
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

void main() {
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
  test(
    'three engines, media, consent, refusal, revocation and departure',
    () async {
      final users = <User>[];
      final voices = <_Audio>[];
      for (final name in ['Ana', 'Dan', 'Ion']) {
        final mesh = FakeMesh();
        final voice = _Audio();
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
      for (int i = 0; i < 3; i++) {
        for (final v in users.skip(i + 1)) {
          final u = users[i];
          await u.core.addContactFromLink(v.link);
          await unlock(u, v);
          connect(u.mesh, v.mesh);
        }
      }
      final [a, b, c] = users;
      final team = await a.core.createGroup('Team', [b.id, c.id]);
      await waitFor(() => users.every((u) => u.core.chatOf(team.id) != null));
      final [x, y, z] = users.map((u) => u.core.groupCalls).toList();
      x.archive = store;
      await waitFor(
        () => users.every(
          (u) => users.every(
            (v) => u == v || u.core.groupCalls.eligible(team.id, v.id),
          ),
        ),
      );
      await x.start(team.id, [b.id, c.id], false);
      await waitFor(() => y.incoming && z.incoming);
      await y.accept();
      expect(x.live, false);
      await z.accept();
      await waitFor(() => x.live && y.live && z.live, 5000);
      voices[0].say(9);
      await waitFor(
        () => voices[1].played.contains(9) && voices[2].played.contains(9),
      );
      x.requestRecording(7);
      await waitFor(() => y.requested && z.requested);
      y.agree();
      await pause(40);
      expect(x.recording, false);
      z.stopRecording();
      await waitFor(() => !x.requested && !y.requested);
      expect(dir.listSync(), isEmpty);
      x.requestRecording(1);
      await waitFor(() => y.requested && z.requested);
      y.agree();
      z.agree();
      await waitFor(() => x.recording && y.recording && z.recording);
      voices[1].say(8);
      await waitFor(() => voices[0].played.contains(8));
      y.stopRecording();
      await waitFor(() => !x.recording && !z.requested);
      await waitFor(() => dir.listSync().any((f) => f.path.endsWith('.rec')));
      final info = (await store.list()).single;
      expect(info.expires - clock, 86400000);
      expect((await store.play(info.id).single).source, 1);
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
