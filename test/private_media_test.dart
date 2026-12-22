import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/alternate_call.dart';
import 'package:ripplo/core/alternate_chat.dart';
import 'package:ripplo/core/private_vault.dart';
import 'package:ripplo/core/group_media.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/ui/components/private_vault_view.dart';
import 'support/pump_screen.dart';
import 'simplex_test.dart' show Mailbox;
import 'group_calls_test.dart' show GroupTestAudio;

class _Wire implements RtcLink {
  late _Wire other;
  late void Function(Uint8List) receive;
  late void Function(bool) connected;
  bool closed = false;
  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) connection,
  ) async {
    receive = packet;
    connected = connection;
    return 'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 192.168.1.25 10001 typ host\r\n';
  }

  @override
  Future<void> answer(String sdp) async {
    connected(true);
    other.connected(true);
  }

  @override
  Future<bool> send(Uint8List bytes) async {
    other.receive(bytes);
    return true;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _Cam extends GroupCamera {
  bool running = false;
  @override
  Future<bool> start(bool front) async => running = true;
  @override
  Future<Uint8List?> next() async =>
      Uint8List.fromList([0, 255, 216, 1, 255, 217]);
  @override
  Future<void> stop() async {
    running = false;
  }
}

class ServiceMailbox extends Mailbox {
  int last = 1;
  @override
  Future<List<SxContact>> contacts() async => [
    (id: 2, connection: 1, latest: last, name: 'hidden', unread: 1),
  ];
  @override
  Future<List<SxContact>> alternateGroups() async => [];
}

class _Mixer extends GroupPlayout {
  final sources = <int>[];
  @override
  Future<void> play(int source, Uint8List packed) async {
    sources.add(source);
  }

  @override
  Future<void> close() async {}
}

void main() {
  for (final video in [false, true]) {
    test(
      'three participants share independent channels, video=$video',
      () async {
        final users = ['a', 'b', 'c'];
        final pending = <(String, String)>[];
        final mics = [for (final _ in users) GroupTestAudio()];
        final players = [for (final _ in users) _Mixer()];
        final wires = [for (final _ in users) <_Wire>[]];
        for (final (u, v) in [(0, 1), (0, 2), (1, 2)]) {
          final x = _Wire(), y = _Wire();
          x.other = y;
          y.other = x;
          wires[u].add(x);
          wires[v].add(y);
        }
        final calls = [
          for (var i = 0; i < 3; i++)
            AlternateCall(
              permitted: () => true,
              signal: (id, msg) async {
                expect(id, -4);
                pending.add((users[i], msg));
                return 1;
              },
              audio: () async => mics[i],
              playout: () => players[i],
              create: () => wires[i].removeAt(0),
              camera: _Cam(),
              changed: () {},
            ),
        ];
        for (final c in calls) {
          addTearDown(c.dispose);
        }
        RoomRoster roster(int i) =>
            (self: users[i], names: {for (final u in users) u: u});
        Future<void> drain() async {
          while (pending.isNotEmpty) {
            final (from, body) = pending.removeAt(0);
            for (var i = 0; i < 3; i++) {
              if (from == users[i]) continue;
              await calls[i].inputRoom(-4, roster(i), (
                member: from,
                item: (
                  mine: false,
                  id: 1,
                  status: '',
                  time: DateTime.now(),
                  body: body,
                ),
              ));
            }
          }
          await Future<void>.delayed(Duration.zero);
        }

        await calls.first.dialRoom(-4, roster(0), video);
        final invite = pending.first.$2;
        await calls[1].inputRoom(-4, roster(1), (
          member: 'other',
          item: (
            mine: false,
            id: 1,
            status: '',
            time: DateTime.now(),
            body: invite,
          ),
        ));
        expect(calls[1].active, false);
        await drain();
        expect(calls.last.stage, SecondaryStage.incoming);
        await calls[1].accept();
        await drain();
        expect(calls.first.participants.values, ['b']);
        expect(calls.last.participants, isEmpty);
        await calls.last.accept();
        await drain();
        for (final call in calls) {
          expect(call.stage, SecondaryStage.live);
          expect(call.participants, hasLength(2));
        }
        for (final mic in mics) {
          mic.say(4);
        }
        for (var i = 0; i < 3; i++) {
          expect(players[i].sources, unorderedEquals([0, 1, 2]..remove(i)));
        }
        calls.last.mute();
        mics.last.say(3);
        expect(players.first.sources, hasLength(2));
        if (video) {
          await calls.first.toggleCamera();
          await Future<void>.delayed(const Duration(milliseconds: 300));
          for (final c in calls.skip(1)) {
            expect(c.images.keys, ['a']);
          }
          await calls.first.toggleCamera();
          expect(calls.last.images, isEmpty);
        }
        calls.last.end();
        await drain();
        expect(calls.first.participants.values, ['b']);
        calls.first.checkRoom((self: 'a', names: {'a': 'a', 'b': 'b'}));
        expect(calls.first.active, false);
      },
    );
  }
  test(
    'AV requires acceptance, handles two directions, mute, camera off and hangup',
    () async {
      final x = _Wire(), y = _Wire();
      x.other = y;
      y.other = x;
      final camera = _Cam(), a = GroupTestAudio(), b = GroupTestAudio();
      final left = <String>[], right = <String>[];
      SxText item(String text) =>
          (id: 1, mine: false, body: text, status: '', time: DateTime.now());
      final alice = AlternateCall(
        permitted: () => true,
        signal: (id, text) async {
          left.add(text);
          return 1;
        },
        audio: () async => a,
        changed: () {},
        create: () => x,
        camera: camera,
      );
      final bob = AlternateCall(
        permitted: () => true,
        signal: (id, text) async {
          right.add(text);
          return 1;
        },
        audio: () async => b,
        changed: () {},
        create: () => y,
      );
      addTearDown(alice.dispose);
      addTearDown(bob.dispose);
      await alice.dial(2, true);
      final invite = item(left.single);
      await bob.input(1, invite);
      expect(bob.stage, SecondaryStage.incoming);
      expect(right, isEmpty);
      await bob.accept();
      await alice.input(9, item(right.single));
      expect(alice.stage, SecondaryStage.outgoing);
      await alice.input(2, item(right.single));
      await bob.input(1, item(left.last));
      await alice.input(2, item(right.last));
      await Future<void>.delayed(Duration.zero);
      expect(alice.stage, SecondaryStage.live);
      expect(bob.stage, SecondaryStage.live);
      a.say(4);
      b.say(6);
      expect(b.played, [4]);
      expect(a.played, [6]);
      alice.mute();
      a.say(7);
      expect(b.played, [4]);
      expect(camera.running, false);
      await alice.toggleCamera();
      await Future<void>.delayed(const Duration(milliseconds: 310));
      expect(bob.frame, isNotNull);
      await alice.toggleCamera();
      expect(bob.frame, isNull);
      alice.end();
      await bob.input(1, item(left.last));
      await bob.input(1, invite);
      expect(bob.active, false);
      expect(x.closed && y.closed, true);
      await alice.dial(2, false);
      await bob.input(1, item(left.last));
      expect(bob.stage, SecondaryStage.incoming);
      bob.end();
      await alice.input(2, item(right.last));
      expect(alice.active, false);
      expect(bob.active, false);
    },
  );
  test('no call or signalling when direct media is prohibited', () async {
    final blocked = AlternateCall(
      permitted: () => false,
      signal: (_, _) async => fail('sent'),
      audio: () async => fail('mic'),
      changed: () {},
    );
    await expectLater(blocked.dial(4, false), throwsStateError);
    expect(blocked.active, false);
  });
  test(
    'background emits generic alerts once per new item and respects revocation',
    () async {
      final vault = PrivateVault(
        Db(MemoryRawStore(), Vault(List.filled(32, 5))),
      );
      final main = (await vault.open(() async => true))!;
      await vault.configure(main, '82736182');
      main.lock();
      final guest = (await vault.enter('82736182'))!;
      var online = true;
      final engine = ServiceMailbox();
      final chat = AlternateChat(
        guest,
        () => online,
        open: (_) async => engine,
      );
      addTearDown(chat.close);
      await chat.prepare();
      await chat.connect('Guest');
      final events = <String>[];
      expect(
        chat.retain(await chat.contacts(), (action) async {
          events.add(action);
          return true;
        }),
        true,
      );
      guest.lock();
      await expectLater(chat.contacts(), throwsStateError);
      await chat.checkAlerts();
      expect(events, isEmpty);
      engine.last++;
      await chat.checkAlerts();
      await chat.checkAlerts();
      expect(events, ['notify']);
      online = false;
      await chat.checkAlerts();
      expect(engine.running, false);
      expect(events, ['notify', 'clear']);
    },
  );
  testWidgets('closing vault during read still clears decrypted bytes', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    final bytes = Uint8List.fromList([97]);
    await pumpScreen(
      tester,
      VaultPreview(
        file: (id: 'a', name: 'test.txt', size: 1),
        read: () => pending.future,
        back: () {},
      ),
      theme: Brightness.dark,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(bytes);
    await tester.pump();
    expect(bytes.single, 0);
  });
  testWidgets('vault displays UTF-8 locally and releases source bytes', (
    tester,
  ) async {
    final bytes = Uint8List.fromList('Private file'.codeUnits);
    await pumpScreen(
      tester,
      VaultPreview(
        file: (id: 'a', name: 'test.txt', size: bytes.length),
        read: () async => bytes,
        back: () {},
      ),
      theme: Brightness.dark,
    );
    await tester.pump();
    expect(find.text('Private file'), findsOneWidget);
    expect(bytes.every((v) => v == 0), true);
  });
}
