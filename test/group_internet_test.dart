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
import 'simplex_test.dart' show Mailbox;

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
    final m = peers[id]!;
    m.messages[id]!.add(text);
    final item = submissions.length + 1;
    submissions[item] = 'sndSent';
    m.notifications?.add(null);
    return item;
  }
}

class _Rtc implements RtcLink {
  _Rtc(this.owner);
  final int owner;
  static final links = <_Rtc>[];
  late void Function(Uint8List) receive;
  late void Function(bool) connection;
  _Rtc? other;
  bool closed = false, stall = false;
  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) state,
  ) async {
    receive = packet;
    connection = state;
    if (offer != null) {
      other = links[int.parse(offer.split('a=index:').last.trim())];
      other!.other = this;
    }
    final index = links.length;
    links.add(this);
    return 'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 192.168.1.25 10001 typ host\r\na=index:$index\r\n';
  }

  @override
  Future<void> answer(String sdp) async {
    if (!closed && !other!.closed) {
      connection(true);
      other!.connection(true);
    }
  }

  @override
  Future<bool> send(Uint8List frame) async {
    if (closed || other!.closed) return false;
    if (!stall) other!.receive(frame);
    return true;
  }

  @override
  Future<void> close() async {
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
          expect(c.arguments['stun'], false);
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
  for (final video in [false, true]) {
    test(
      'SimpleX group video=$video, late fourth peer and repair without unmuting',
      () async {
        nodes.clear();
        _Mail.invites.clear();
        _Rtc.links.clear();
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
          final m = StableMesh(), mail = _Mail(), voice = GroupTestAudio();
          voices.add(voice);
          final core = Core(
            mesh: m,
            raw: MemoryRawStore(),
            timing: timing,
            notifier: (_) {},
            mobileFactory: () async => mail,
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
        bool paired() => users.every(
          (u) => users.every((v) => v == u || u.core.rtc.available(v.id)),
        );
        await waitFor(paired, 18000);
        for (final u in users) {
          u.mesh.offline = true;
          u.state.neighbors.clear();
        }
        final rooms = users.map((u) => u.core.groupCalls).toList();
        final x = rooms.first;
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
      },
      timeout: const Timeout(Duration(seconds: 110)),
    );
  }
}
