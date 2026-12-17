import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'call_audio_test.dart' show FakeBackend, loadSystemOpus, sine;
import 'core_msgs_test.dart' hide main;

void main() {
  final codecs = loadSystemOpus();
  setUp(nodes.clear);

  test(
    'two LAN peers exchange audible Opus through the local packet path',
    () async {
      Future<User> make(String name, FakeBackend backend) async {
        final mesh = FakeMesh();
        final core = Core(
          mesh: mesh,
          raw: MemoryRawStore(),
          notifier: (_) {},
          timing: timing,
          audio: CoreAudio(
            supported: () => true,
            create: () async => OpusCallAudio(backend, codecs: codecs),
            ensureMic: () async {},
          ),
        );
        addTearDown(core.close);
        await core.init();
        await core.createProfile(name);
        return User(
          mesh,
          core,
          core.state.profile!.ripploId,
          core.myInviteLink(),
        );
      }

      final x = FakeBackend(), y = FakeBackend();
      final a = await make('Mara', x), b = await make('Dan', y);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      connect(a.mesh, b.mesh);
      await waitFor(
        () =>
            a.core.neighborOf(b.id, null)?.medium == 'lan' &&
            b.core.neighborOf(a.id, null)?.medium == 'lan',
      );
      await a.core.startCall(b.id);
      await waitFor(() => b.state.call?.status == 'ringing');
      await b.core.acceptCall();
      await waitFor(
        () =>
            a.state.call?.status == 'active' &&
            b.state.call?.status == 'active',
      );
      expect(a.state.call!['internetPath'], isNull);
      expect(b.state.call!['internetPath'], isNull);
      for (var i = 0; i < 12; i++) {
        x.emit(sine(i, 0.6));
        y.emit(sine(i, 0.2));
        await pause(20);
      }
      await waitFor(() => x.played.length >= 9 && y.played.length >= 9, 2500);
      int peak(FakeBackend output) => output.played
          .expand((bytes) => Int16List.sublistView(bytes))
          .fold(0, (v, s) => v > s.abs() ? v : s.abs());
      expect(peak(x), inInclusiveRange(3000, 12000));
      expect(peak(y), greaterThan(14000));
      a.core.hangUp();
      await waitFor(() => b.state.call?.status == 'ended');
      expect(x.stopped, 1);
      expect(y.stopped, 1);
    },
    skip: codecs == null ? 'Requires libopus.so.0' : false,
  );
}
