import 'dart:typed_data' show Int16List;
import 'dart:io';
import 'dart:math' show pi, sin;
import 'package:ripplo/core/call_audio_engine.dart';
import 'call_audio_test.dart' show loadSystemOpus;
import 'dart:async' show Completer;
import 'dart:convert';
import 'support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;
import 'package:image/image.dart' as img;
import 'support/fixtures.dart' show fixturePng;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/group_media.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'core_msgs_test.dart' hide main;
import 'group_calls_test.dart' show GroupTestAudio;
import 'internet_routes_test.dart' show StableMesh;
import 'simplex_test.dart' show MailboxGateway, Mailbox, LocalEngine;

// Use a short independent Opus batch for each synthetic voice marker.
// Check the actual encoded bytes and decoded energy at every receiver.
class _LabAudio extends GroupTestAudio {
  final codecs = loadSystemOpus()!;
  static final markers = <String, int>{};
  @override
  void say(int value) {
    final enc = codecs.encoder();
    try {
      final frames = List.generate(
        3,
        (i) => enc.encode(
          Int16List.fromList(
            List.generate(
              callFrame,
              (j) =>
                  (11000 *
                          sin(
                            2 *
                                pi *
                                (250 + value * 100) *
                                (i * callFrame + j) /
                                callRate,
                          ))
                      .round(),
            ),
          ),
        ),
      );
      markers[frames.map(base64Encode).join('.')] = value;
      capture(frames);
    } finally {
      enc.destroy();
    }
  }

  @override
  void play(List<Uint8List> frames) {
    final dec = codecs.decoder();
    try {
      final value = markers[frames.map(base64Encode).join('.')]!;
      int samples = 0, peak = 0;
      for (final packet in frames) {
        final pcm = dec.decode(packet);
        samples += pcm.length;
        for (final v in pcm) {
          if (v.abs() > peak) peak = v.abs();
        }
      }
      if (samples == 3 * callFrame && peak > 1000) played.add(value);
    } finally {
      dec.destroy();
    }
  }
}

class _Mail extends Mailbox {
  static final invites = <_Mail>[];
  final peers = <int, _Mail>{};
  final messages = <int, List<String>>{};
  @override
  Future<({int connection, String link})> invite({String? host}) async {
    invites.add(this);
    final n = invites.length;
    return (connection: n, link: 'simplex:/invitation#test$n');
  }

  @override
  Future<int> join(String link, {String? host}) async {
    final n = int.parse(link.split('#test').last);
    final m = invites[n - 1];
    m.peers[n] = this;
    peers[n] = m;
    messages[n] = [];
    m.messages[n] = [];
    return n;
  }

  @override
  Future<List<SxContact>> contacts() async => [
    for (final n in peers.keys)
      (id: n, connection: n, latest: messages[n]!.length, name: '', unread: 0),
  ];
  @override
  Future<({int cursor, List<String> frames})> packets(
    int id,
    int after,
  ) async => (
    cursor: messages[id]!.length,
    frames: messages[id]!.skip(after).map((s) => s.substring(3)).toList(),
  );
  @override
  Future<int> send(int id, String text) async {
    if (text.length > 12000) {
      throw const FormatException('Oversized SMP message');
    }
    final m = peers[id]!;
    m.messages[id]!.add(text);
    final item = submissions.length + 1;
    submissions[item] = 'sndSent';
    m.notifications?.add(null);
    return item;
  }
}

class _SelectiveMesh extends StableMesh {
  String? impaired;
  int dropped = 0;
  @override
  Future<void> sendApp(String node, Uint8List payload) async {
    if (node == impaired && payload.length > 150) {
      dropped++;
      return;
    }
    await super.sendApp(node, payload);
  }
}

class _Rtc implements RtcLink {
  _Rtc(this.owner);
  final int owner;
  static Process? worker;
  static final descriptions = <String, _Rtc>{};
  final description = Completer<String>();
  int token = -1;
  static Future<void> startLab() async {
    descriptions.clear();
    final process = worker = await Process.start('node', [
      'tool/simplex/group_rtc.cjs',
    ]);
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final m = jsonDecode(line);
          final link = links[m['id'] as int];
          if (link.closed) return;
          switch (m['kind']) {
            case 'description':
              descriptions[m['value']] = link;
              link.description.complete(m['value']);
            case 'open':
              link.connection(m['value']);
            case 'packet':
              link.receive(base64Decode(m['value']));
            case 'error':
              fail('Local WebRTC worker failed');
          }
        });
    addTearDown(() async {
      await process.stdin.close();
      expect(await process.exitCode, 0);
      worker = null;
    });
  }

  void command(String op, [String? data]) =>
      worker!.stdin.writeln(jsonEncode({'id': token, 'op': op, 'data': data}));

  static final links = <_Rtc>[];
  late void Function(Uint8List) receive;
  late void Function(bool) connection;
  _Rtc? other;
  bool closed = false, stall = false, established = false;
  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) state,
  ) async {
    receive = packet;
    connection = (open) {
      established = open;
      state(open);
    };
    if (worker != null) {
      token = links.length;
      links.add(this);
      if (offer != null) {
        other = descriptions[offer]!;
        other!.other = this;
      }
      command('start', offer);
      return description.future;
    }
    if (offer != null) {
      other = links[int.parse(offer.split('a=index:').last.trim())];
      other!.other = this;
    }
    final index = links.length;
    links.add(this);
    return 'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 2606:4700:4700::1111 10001 typ host\r\na=index:$index\r\n';
  }

  @override
  Future<void> answer(String sdp) async {
    if (!closed && !other!.closed) {
      if (worker != null) {
        command('answer', sdp);
        return;
      }
      connection(true);
      other!.connection(true);
    }
  }

  @override
  Future<bool> send(Uint8List frame) async {
    if (closed || other!.closed) return false;
    if (!stall) {
      if (worker != null) {
        command('send', base64Encode(frame));
      } else {
        other!.receive(frame);
      }
    }
    return true;
  }

  @override
  Future<void> close() async {
    if (worker != null && !closed) command('close');
    closed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'group channel isolates three tokens and preserves relay-only options',
    (tester) async {
      const channel = MethodChannel('messenger/simplexRtc');
      const codec = StandardMethodCodec();
      final bridge = tester.binding.defaultBinaryMessenger;
      final tokens = <String>[];
      Future<void> emit(String token, String event, Object data) =>
          bridge.handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(
              MethodCall(event, {'token': token, 'value': data}),
            ),
            (_) {},
          );
      bridge.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'start') {
          expect(c.arguments['group'], true);
          expect(c.arguments['relayOnly'], true);
          expect(c.arguments.containsKey('stun'), false);
          final id = c.arguments['token'] as String;
          tokens.add(id);
          await emit(id, 'description', 'description');
        }
        return true;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
      final tracks = List.generate(3, (_) => AndroidRtcLink.group());
      final received = <int>[];
      for (int i = 0; i < 3; i++) {
        final source = i;
        await tracks[i].start(
          RtcOptions.turn('turns:relay.example.org:443', 'user', 'secret'),
          null,
          (_) => received.add(source),
          (_) {},
        );
      }
      expect(tokens.toSet(), hasLength(3));
      await tracks[1].close();
      for (final id in tokens) {
        await emit(id, 'packet', Uint8List(20));
      }
      expect(received, [0, 2]);
      for (final link in tracks) {
        await link.close();
      }
    },
  );
  for (final (video, migrate) in [
    (false, false),
    (true, false),
    (true, true),
    (false, true),
  ]) {
    test(
      migrate
          ? video
                ? 'Group migration Wi-Fi Direct to internet and back over Bluetooth'
                : 'Group migration from internet to local respects per-peer opt-out'
          : 'SimpleX group video=$video, late fourth peer and repair without unmuting',
      () async {
        final env = Platform.environment;
        final native = env['TEST_GROUP_SMP'] == '1';
        final dir = await Directory.systemTemp.createTemp('group-smp-');
        addTearDown(() => dir.delete(recursive: true));
        Future<SimplexChat> client(int n) async {
          if (!native) return _Mail();
          final smp = File(env['TEST_SMP_FILE']!).readAsStringSync().trim();
          if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
            fail('Private loopback only');
          }
          return LocalEngine(
            await NativeSimplex.open(
              '${dir.path}/peer$n',
              hex(random(32)),
              library: env['TEST_SIMPLEX_LIB']!,
            ),
            smp,
          );
        }

        nodes.clear();
        _Mail.invites.clear();
        _Rtc.links.clear();
        final realRtc = env['TEST_GROUP_WEBRTC'] == '1';
        if (realRtc) await _Rtc.startLab();
        final users = <User>[], voices = <GroupTestAudio>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final jpg = Uint8List.fromList([
          0,
          ...img.encodeJpg(img.decodePng(fixturePng(160, 120))!),
        ]);
        messenger.setMockMethodCallHandler(
          GroupPlayout.channel,
          (call) async => call.method == 'groupImage' ? jpg : true,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(GroupPlayout.channel, null),
        );
        for (int i = 0; i < 4; i++) {
          final index = i;
          final m = _SelectiveMesh(),
              mail = await client(index),
              voice = realRtc ? _LabAudio() : GroupTestAudio();
          voices.add(voice);
          final core = Core(
            mesh: m,
            raw: MemoryRawStore(),
            timing: timing,
            notifier: (_) {},
            mobileFactory: () async => mail,
            torGateway: MailboxGateway(),
            rtcFactory: () => _Rtc(index),
            audio: CoreAudio(
              supported: () => true,
              ensureMic: () async {},
              create: () async => voice,
            ),
          );
          await core.init();
          await core.createProfile('Test $i');
          addTearDown(core.close);
          users.add(User(m, core, core.me.id, core.myInviteLink()));
          m.emit('networkRoute', {'kind': 'wifi', 'generation': 1});
        }
        for (int i = 0; i < 4; i++) {
          final u = users[i];
          for (final v in users.skip(i + 1)) {
            await u.core.addContactFromLink(v.link);
            await unlock(u, v);
            connect(u.mesh, v.mesh);
          }
        }
        final a = users.first;
        final ids = users.skip(1).map((u) => u.id).toList();
        final team = await a.core.createGroup('Internet', ids);
        await waitFor(() => users.every((u) => u.core.chatOf(team.id) != null));
        for (final u in ([...users]..sort((x, y) => y.id.compareTo(x.id)))) {
          await u.core.mobile.enable(await u.core.mobile.policy());
        }
        for (final u in users) {
          u.core.rtc.approveDirectCall = (peers) async => peers.every(ids.toSet().union({a.id}).contains);
        }
        bool paired() => users.every(
          (u) => users.every((v) => v == u || u.core.rtc.available(v.id)),
        );
        await waitFor(paired, native ? 45000 : 18000);
        if (migrate) {
          final trio = users.take(3).toList();
          final rooms = trio.map((u) => u.core.groupCalls).toList();
          void route(User u, User v, String? medium) {
            if (medium == null) {
              u.mesh.neighbors.remove(v.mesh.node);
            } else {
              u.mesh.neighbors.add(v.mesh.node);
            }
            u.mesh.emit('neighbor', {
              'node': v.mesh.node,
              'up': medium != null,
              'medium': medium,
              'kbps': 1000,
            });
          }

          void pair(User u, User v, String? medium) {
            route(u, v, medium);
            route(v, u, medium);
          }

          for (final v in trio.skip(1)) {
            pair(a, v, 'wifi-direct');
          }
          final x = rooms.first;
          if (!video) {
            // A-C refuses local switching. A-B can move even while C stays online.
            await trio.last.core.rtc.configure(
              a.id,
              RtcOptions.turn('turns:relay.example.org:443', 'user', 'test', wifiHandover: false),
            );
            await x.start(team.id, ids.take(2).toList(), false, online: true);
            for (final r in rooms.skip(1)) {
              await waitFor(() => r.incoming, 10000);
              await r.accept();
            }
            await waitFor(() => rooms.every((r) => r.live), 18000);
            final id = x.sessionId;
            await pause(5600);
            final links = _Rtc.links
                .where((l) => l.owner == 0 && !l.closed)
                .toList();
            expect(links, hasLength(2));
            for (final link in links) {
              link.stall = link.other!.stall = true;
            }
            voices.first.say(21);
            await waitFor(() => voices[1].played.contains(21), 3000);
            await pause(150);
            expect(voices[2].played, isEmpty);
            for (final link in links) {
              link.stall = link.other!.stall = false;
            }
            pair(a, trio[1], null);
            await waitFor(() => !x.eligible(team.id, ids.first));
            voices.first.say(22);
            await waitFor(
              () =>
                  voices[1].played.contains(22) &&
                  voices[2].played.contains(22),
              3000,
            );
            expect(rooms.every((r) => r.live && r.sessionId == id), true);
            for (final r in rooms) {
              r.leave();
            }
            expect(_Rtc.links.every((l) => l.closed), true);
            return;
          }
          await x.start(team.id, ids.take(2).toList(), true);
          for (final r in rooms.skip(1)) {
            await waitFor(() => r.incoming, 10000);
            await r.accept();
          }
          await waitFor(() => rooms.every((r) => r.live), 12000);
          final id = x.sessionId;
          await waitFor(
            () =>
                _Rtc.links.where((l) => !l.closed && l.established).length == 6,
            18000,
          );
          await waitFor(() => rooms[1].image(a.id) != null, 8000);
          rooms[2].mute();
          Future<void> check(int value) async {
            voices[0].say(value);
            voices[1].say(value + 10);
            await waitFor(
              () =>
                  voices[1].played.contains(value) &&
                  voices[2].played.contains(value) &&
                  voices.first.played.contains(value + 10),
              5000,
            );
            expect(voices[1].played.where((v) => v == value), hasLength(1));
            expect(rooms.every((r) => r.live && r.sessionId == id), true);
            expect(rooms[2].muted, true);
            expect(x.cameraOn, true);
          }

          await check(1);
          // Control packets still pass while large local media batches are lost.
          await pause(4500);
          final mesh = a.mesh as _SelectiveMesh;
          // Fail during active speech with a fresh local ACK.
          for (var i = 0; i < 10; i++) {
            voices[0].say(40 + i);
            await pause(100);
          }
          mesh.impaired = trio[1].mesh.node;
          final burst = List.generate(30, (i) => 15 + i % 20);
          for (final sample in burst) {
            voices[0].say(sample);
            await pause(100);
          }
          await pause(500);
          for (final voice in voices.skip(1).take(2)) {
            expect(
              voice.played.where((v) => v >= 15 && v < 35),
              orderedEquals(burst),
            );
          }
          mesh.impaired = null;
          await pause(4500);
          mesh.impaired = trio[1].mesh.node;
          for (var i = 0; i < 20; i++) {
            voices[0].say(15 + i);
            await pause(400);
          }

          await pause(500);
          for (var i = 1; i <= 2; i++) {
            expect(
              voices[i].played.where((v) => v >= 15 && v < 35),
              orderedEquals([...burst, ...List.generate(20, (j) => j + 15)]),
            );
          }
          expect(mesh.dropped, greaterThan(0));
          expect(rooms[1].image(a.id), isNotNull);
          expect(rooms[2].image(a.id), isNotNull);
          expect(rooms.every((r) => r.live && r.sessionId == id), true);
          mesh.impaired = null;
          voices[0].say(36);
          await pause(500);
          for (final voice in voices.skip(1).take(2)) {
            expect(voice.played.where((v) => v == 36), hasLength(1));
          }
          // Only A-B loses local connectivity. A-C still uses Wi-Fi Direct.
          pair(a, trio[1], null);
          a.mesh.emit('networkRoute', {'kind': 'mobile', 'generation': 2});
          await check(2);
          await x.camera();
          await waitFor(() => rooms[1].image(a.id) == null, 5000);
          await x.camera();
          await waitFor(() => rooms[1].image(a.id) != null, 5000);
          for (final medium in ['l2cap', 'ble', 'wifi-direct']) {
            pair(a, trio[1], medium);
            await waitFor(
              () =>
                  x.eligible(team.id, ids.first) &&
                  rooms[1].eligible(team.id, a.id),
              5000,
            );
            await pause(2600);
            // Blackhole both WebRTC directions so only local delivery can pass.
            final links = _Rtc.links
                .where((l) => l.owner == 0 && l.other?.owner == 1 && !l.closed)
                .toList();
            expect(links, isNotEmpty);
            for (final l in links) {
              l.stall = l.other!.stall = true;
            }
            await check(3 + ['l2cap', 'ble', 'wifi-direct'].indexOf(medium));
            // A cached image cannot satisfy this check. Require a newly
            // received camera frame while both internet directions are blocked.
            final previous = rooms[1].image(a.id);
            await waitFor(() {
              final frame = rooms[1].image(a.id);
              return frame != null && !identical(frame, previous);
            }, 2500);
            expect(rooms[1].image(a.id), jpg);
            for (final l in links) {
              l.stall = l.other!.stall = false;
            }
            pair(a, trio[1], null);
            await waitFor(
              () =>
                  !x.eligible(team.id, ids.first) &&
                  !rooms[1].eligible(team.id, a.id),
              1500,
            );
            await check(6 + ['l2cap', 'ble', 'wifi-direct'].indexOf(medium));
          }
          x.leave();
          await waitFor(
            () => rooms.skip(1).every((r) => !r.participants.contains(a.id)),
            8000,
          );
          for (final r in rooms) {
            r.leave();
          }
          expect(_Rtc.links.every((l) => l.closed), true);
          return;
        }
        for (final u in users) {
          u.mesh.offline = true;
          u.state.neighbors.clear();
        }
        final rooms = users.map((u) => u.core.groupCalls).toList();
        final x = rooms.first;
        // Only SimpleX remains. An authenticated restriction must block
        // both ends of a call before the group can invite the fourth peer.
        if (video) {
          await a.core.moderate(team.id, 'role', ids.first, value: 'moderator');
          Future<void> synced(int revision) => waitFor(
            () => users.every(
              (u) => u.core.chatOf(team.id)!.revision == revision,
            ),
            native ? 45000 : 10000,
          );
          await synced(1);
          await users[1].core.moderate(team.id, 'mute', ids.last, value: 30);
          await synced(2);
          expect(x.eligible(team.id, ids.last, online: true), false);
          expect(rooms.last.eligible(team.id, a.id, online: true), false);
          await a.core.moderate(team.id, 'mute', ids.last, value: 0);
          await synced(3);
          expect(x.eligible(team.id, ids.last, online: true), true);
        }
        await expectLater(a.core.rtc.configure(
          ids.first, RtcOptions.turn('turn:relay.example.org:3478', 'client', 'test'),
        ), throwsFormatException);
        a.state.settings['relayOnly'] = true;
        expect(x.eligible(team.id, ids.first, online: true), false);
        a.state.settings['relayOnly'] = false;
        await x.start(team.id, ids.take(2).toList(), video, online: true);
        for (final r in rooms.skip(1).take(2)) {
          await waitFor(() => r.incoming, 10000);
          await r.accept();
        }
        await waitFor(() => rooms.take(3).every((r) => r.live), 18000);
        expect(rooms.last.busy, false);
        final id = x.sessionId;
        x.addParticipant(ids.last);
        await waitFor(
          () => rooms.take(3).every((r) => r.candidate != null),
          10000,
        );
        rooms[1].answerAddition(false);
        await waitFor(() => rooms.every((r) => r.candidate == null), 10000);
        expect(rooms.last.busy, false);
        x.addParticipant(ids.last);
        await waitFor(
          () => rooms.take(3).every((r) => r.candidate != null),
          10000,
        );
        rooms[1].answerAddition(true);
        expect(rooms.last.busy, false);
        rooms[2].answerAddition(true);
        await waitFor(() => rooms.last.incoming, 10000);
        expect(x.live, true);
        await rooms.last.accept();
        await waitFor(
          () => rooms.every(
            (r) => r.live && !r.recovering && r.participants.length == 4,
          ),
          25000,
        );
        if (realRtc) {
          expect(_Rtc.descriptions.length, greaterThanOrEqualTo(12));
          expect(voices.every((v) => v is _LabAudio), true);
        }
        voices.last.say(4);
        await waitFor(() => voices.take(3).every((v) => v.played.contains(4)));
        if (video) {
          await waitFor(() => rooms.last.image(a.id) != null);
          expect(rooms.last.image(a.id), jpg);
          await x.camera();
          await waitFor(() => rooms.last.image(a.id) == null);
        }
        x.mute();
        final broken = _Rtc.links.firstWhere((l) => l.owner == 0 && !l.closed);
        a.mesh.emit('networkRoute', {'kind': 'mobile', 'generation': 2});
        broken.connection(false);
        broken.other!.connection(false);
        expect(x.recovering, true);
        voices.last.say(5);
        await waitFor(() => voices[1].played.contains(5));
        await waitFor(() => rooms.every((r) => r.live && !r.recovering), 20000);
        expect(x.sessionId, id);
        expect(x.muted, true);
        voices[broken.other!.owner].say(6);
        await waitFor(() => voices.first.played.contains(6));
        expect(x.cameraOn, false);
        if (video) {
          final silent = _Rtc.links.firstWhere(
            (l) => l.owner == 0 && !l.closed,
          );
          silent.stall = true;
          await waitFor(
            () => silent.closed && rooms.every((r) => r.live && !r.recovering),
            30000,
          );
          expect(x.sessionId, id);
          expect(x.muted, true);
          expect(x.cameraOn, false);
          x.mute();
          voices.first.say(7);
          await waitFor(() => voices[silent.other!.owner].played.contains(7));
        }
        for (final r in rooms) {
          r.leave();
        }
        expect(_Rtc.links.every((l) => l.closed), true);
        if (video) {
          await a.core.moderate(team.id, 'remove', ids.last);
          await waitFor(
            () =>
                users.last.core.chatOf(team.id)!.excluded &&
                (team['pendingMod'] as List).isEmpty,
            18000,
          );
          expect(x.eligible(team.id, ids.last, online: true), false);
          await a.core.moderate(team.id, 'add', ids.last);
          await waitFor(
            () =>
                users.every((u) => u.core.chatOf(team.id)!.revision == 5) &&
                (team['pendingMod'] as List).isEmpty,
            18000,
          );
          expect(users.last.core.chatOf(team.id)!.excluded, false);
          await a.core.moderate(team.id, 'transfer', ids.last);
          final successor = users.last.core.chatOf(team.id)!;
          await waitFor(() => successor.handoff?['phase'] == 'invited', 18000);
          await users.last.core.moderate(
            team.id,
            'acceptOwner',
            team['owner'] as String,
            value: successor.handoff!['ticket'],
          );
          await waitFor(
            () => users.every(
              (u) =>
                  u.core.chatOf(team.id)!['owner'] == ids.last &&
                  !u.core.chatOf(team.id)!.frozen,
            ),
            18000,
          );
          // Simulate the former administrator reopening a pre-transfer row.
          // All four clients are still isolated from local mesh transports.
          team['owner'] = a.id;
          team['groupRevision'] = 5;
          team['recoverAuthority'] = true;
          await a.core.moderate(team.id, 'checkOwner', a.id);
          await waitFor(() => !team.frozen, 18000);
          expect(team['owner'], ids.last);
          expect(team.role(ids.first), 'moderator');
          expect(team.role(a.id), 'member');
          expect(x.eligible(team.id, ids.last, online: true), true);
        }
      },
      timeout: const Timeout(Duration(seconds: 110)),
    );
  }
}
