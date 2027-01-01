part of 'messenger_core.dart';

const _groupTag = 7;

// Independent of the audio clock. One weak peer is paced separately in _frame.
int groupCaptureInterval({required bool conserve, required bool complete,
    required int peers, required bool allSlow, bool fastLocal = false}) {
  if (conserve || !complete || allSlow) return 330;
  return peers >= 3 ? 200 : fastLocal ? 80 : 100;
}

bool _groupLocal(String? medium) =>
    isCallWifi(medium) || isCallBluetooth(medium);

// A route is proven only by an encrypted round trip on that same path.
// Media sequence numbers remain room-wide across both paths.
class _GroupPath {
  Uint8List? challenge;
  int issued = 0, confirmed = -10000, answered = -10000;
  int requestSeq = -1, roundTrip = 0;
  bool fresh(int ms) => ms - confirmed < 4000;
}

class _GroupRoutes {
  final local = _GroupPath(), net = _GroupPath();
  String? node, medium;
  int overlapUntil = 0;
  // A small challenge can cross a path that drops full JPEGs. Remember
  // only sequence numbers, never another copy of camera data.
  final videoSent = <int, int>{};
  int lastVideoAck = -1, lastVideoReply = -2000, receivedVideo = -1;
  int? waitingSince;
  int lastLocalVideo = -10000;
  final audioSent = <int, int>{};
  int audioAckAt = -10000,
      lastAudioAck = -1,
      lastAudioReply = -10000,
      receivedAudio = -1;
  int retryMs = 55;
  final pendingAudio = <int, Future<void> Function()>{};
  bool audioBackup(int ms) => ms - audioAckAt >= 1200;

  void sentAudio(int seq, int ms) {
    audioSent[seq] = ms;
    audioSent.removeWhere((_, at) => ms - at > 1600);
  }

  void acknowledgeAudio(int seq, int ms) {
    final at = audioSent.remove(seq);
    if (lastLocalAudio?.seq == seq) lastLocalAudio = null;
    if (at == null || seq <= lastAudioAck || ms - at > 1200) return;
    // Keep the retry just beyond the measured ACK on slow local links.
    // Leave room for the second path before the next batch plays.
    final rtt = ms - at;
    final target = (rtt + (rtt >= 150 ? 12 : 22)).clamp(35, 300);
    retryMs = target > retryMs ? target : (retryMs * 7 + target) ~/ 8;
    lastAudioAck = seq;
    audioAckAt = at;
  }

  ({int at, int seq, Uint8List packet})? lastLocalAudio;
  bool needsBackup(int ms) =>
      waitingSince != null && ms - waitingSince! >= 3000;

  void sentVideo(int seq, int ms) {
    if (ms - lastLocalVideo > 2500) {
      videoSent.clear();
      waitingSince = ms;
    }
    lastLocalVideo = ms;
    waitingSince ??= ms;
    videoSent[seq] = ms;
    videoSent.removeWhere((_, time) => ms - time > 3000);
  }

  void acknowledge(int seq, int ms) {
    final sent = videoSent.remove(seq);
    if (sent == null || seq <= lastVideoAck || ms - sent > 2500) return;
    lastVideoAck = seq;
    waitingSince = ms;
  }

  void observe(String? next, String? type) {
    if (node == next && medium == type) return;
    node = next;
    medium = type;
    videoSent.clear();
    lastLocalAudio = null;
    audioSent.clear();
    retryMs = 55;
    audioAckAt = -10000;
    waitingSince = null;
    local.challenge = null;
    local.confirmed = -10000;
  }
}

class _Room {
  _Room(this.group, this.id, this.members, this.video, this.self, this.online)
    : peers = members.where((id) => id != self).toSet();
  final String group, id, self;
  final List<String> members;
  final Set<String> peers;
  final bool video, online;
  final diagnostics = GroupCallDiagnostics();
  final routes = <String, _GroupRoutes>{};
  final links = <String, _GroupLink>{};
  final configs = <String, RtcOptions?>{};
  // Permission is scoped to the current room and its authenticated peers.
  // An invitation, recording vote or a local Wi-Fi join is not IP consent.
  final directApproved = <String>{};
  final onionPeers = <String>{};
  final onionOnlyPeers = <String>{};
  bool routeApproved(String peer) =>
      configs[peer]?.direct != true ||
      (online && directApproved.contains(peer));
  int? addedAt;
  final invitedAt = now();
  int invitationBudget = 40000;
  bool ready(String p) =>
      received.containsKey(p) &&
      (!online ||
          links[p]?.open == true ||
          routes[p]?.local.fresh(clock.elapsedMilliseconds) == true);
  bool get complete => peers.every(ready);
  void drop(String p) {
    diagnostics.drop(members.indexOf(p));
    directApproved.remove(p);
    onionPeers.remove(p);
    onionOnlyPeers.remove(p);
    routes.remove(p);
    links.remove(p)?.close();
    peers.remove(p);
    frames.remove(p);
    videoAt.remove(p);
    nextPicture.remove(p);
    compactAt.remove(p);
    awaitingProgress.remove(p);
    clockOffsets.remove(p);
    incomingRoute.remove(p);
    speakingUntil.remove(p);
    challenges.remove(p);
    answered.remove(p);
    received.remove(p);
    sent.remove(p);
  }

  final identities = <String, String?>{};
  final sent = <String, Uint8List>{};
  final received = <String, Uint8List>{};
  final last = <String, int>{}, seq = <String, int>{};
  final frames = <String, Uint8List>{};
  final compactAt = <String, int>{};
  final nextPicture = <String, int>{};
  final videoAt = <String, int>{};
  final challenges = <String, ({int at, Uint8List nonce})>{};
  final answered = <String, int>{};
  final clockOffsets = <String, int>{};
  final awaitingProgress = <String>{};
  final player = GroupPlayout();
  final speakingUntil = <String, int>{};
  Timer? speechExpiry;
  final clock = Stopwatch()..start();
  final pending = <(String, int, String?, int)>{};
  Timer? invitationTimer;
  Timer? timer, cameraTimer, deadline;
  bool announced = false, starting = false;
  final votes = <String>{}, finished = <String>{};
  final clips = <String>[];
  final mediaPaths = <String>{};
  final incomingRoute = <String, String>{};
  String? request;
  RecordingWriter? writer;
  int keep = 7;
  CallAudio? audio;
  bool? speaker;
  int routeRequest = 0;
  bool listenOnly = false;
  int mediaGeneration = 0;
  bool repairingMic = false;
  int? lastFrames;
  int stalled = 0;
  String? candidate, proposal, extensionId;
  String? proposedIdentity;
  RtcOptions? proposedConfig;
  bool approvingAddition = false;
  final approvals = <String>{};
  Timer? proposalTimer;
  bool joined = false,
      joining = false,
      muted = false,
      front = true,
      opening = false,
      shooting = false;
  int serial = 0;
  int? started;
  bool get host => members.first == self;
  bool get live => joined && (started != null || complete);
}

class GroupCalls extends ChangeNotifier {
  GroupCalls._(this._core);
  final _Base _core;
  final _old = <String>{};
  final _cancelled = <(String, String, String, bool), int>{};
  // Only the authenticated sender can decline its own place. Bind early
  // departures to the exact invitation, including the ordered roster.
  final _declined = <(String, String, bool, bool, String, String), int>{};
  final _camera = GroupCamera();
  _Room? _room;
  String get initiator => _room!.members.first;
  String? get sessionId => _room?.id;
  bool get online => _room?.online == true;
  bool get recovering => live && !_room!.complete;
  String? get candidate => _room?.candidate;
  bool get approvedAddition => _room?.approvals.contains(_room?.self) == true;
  bool get canAdd =>
      candidate == null &&
      host &&
      live &&
      !recovering &&
      !requested &&
      _room!.members.length == 3 &&
      _room!.peers.length == 2;
  Timer? _breakTimer;
  bool get away => _breakTimer != null;
  bool get canRequest =>
      !away &&
      candidate == null &&
      host &&
      live &&
      !recovering &&
      !requested &&
      archive != null &&
      _room!.peers.length == _room!.members.length - 1;
  bool get busy => _room != null || playing;
  bool playing = false;
  String? problem;
  bool get live => _room?.live == true;
  bool get incoming => _room != null && !_room!.host && !_room!.joined;
  bool get host => _room?.host == true;
  bool get video => _room?.video == true;
  bool get cameraOn => _room?.cameraTimer != null;
  bool get muted => _room?.muted == true;
  bool get requested => _room?.request != null;
  bool get recording => _room?.announced == true;
  bool get approved => _room?.votes.contains(_room?.self) == true;
  String? get group => _room?.group;
  List<String> get participants =>
      _room == null ? [] : [_room!.self, ..._room!.peers];
  bool speaking(String peer) {
    final r = _room;
    return r != null && !away && r.ready(peer) &&
        (r.speakingUntil[peer] ?? 0) > r.clock.elapsedMilliseconds;
  }

  void _expireSpeech(_Room r) {
    if (!identical(_room, r)) return;
    final now = r.clock.elapsedMilliseconds;
    final before = r.speakingUntil.length;
    r.speakingUntil.removeWhere((_, until) => until <= now);
    r.speechExpiry = null;
    if (r.speakingUntil.isNotEmpty) {
      final delay = r.speakingUntil.values.reduce(min) - now;
      r.speechExpiry = Timer(Duration(milliseconds: delay), () => _expireSpeech(r));
    }
    if (r.speakingUntil.length != before) notifyListeners();
  }

  String? mediaRoute(String peer) =>
      connected(peer) ? _room?.incomingRoute[peer] : null;

  int? roundTripMs(String peer) {
    final room = _room;
    final path = room?.routes[peer];
    if (room == null || path == null || !room.ready(peer)) return null;
    final now = room.clock.elapsedMilliseconds;
    final active = path.local.fresh(now) ? path.local : path.net;
    return active.fresh(now) && active.roundTrip > 0 ? active.roundTrip : null;
  }

  bool connected(String peer) =>
      peer == _room?.self ? _room!.joined : _room?.ready(peer) == true;
  Uint8List? image(String id) => _room?.frames[id];
  CallArchive? archive;
  Timer? _expiry;
  Future<void> prepare(Vault vault) async {
    if (vault.insecure || !Platform.isAndroid || !_core.mesh.isNative) return;
    try {
      final root = await getApplicationSupportDirectory();
      final store = CallArchive(
        Directory('${root.path}/group-recordings'),
        vault,
      );
      archive = store;
      void unreadable(Object e) =>
          diagLog('recording unreadable ${e.runtimeType}');
      await store.list(startup: true, onUnreadable: unreadable);
      if (archive == store) {
        _expiry = Timer.periodic(const Duration(hours: 1), (_) {
          fire(
            store.list(onUnreadable: unreadable).catchError((Object e) {
              diagLog('recording expiry failed ${e.runtimeType}');
              return <RecordingInfo>[];
            }),
          );
        });
      }
    } catch (e) {
      diagLog('recording storage failed ${e.runtimeType}');
    }
  }

  bool eligible(
    String group,
    String peer, {
    bool online = false,
    bool ongoing = false,
  }) {
    final chat = _core.chatOf(group), c = _core.contactOf(peer);
    return !_core._delivery.closed &&
        !_core.internet.radioOnly &&
        chat?.type == 'group' &&
        chat?.excluded == false &&
        chat?.members?.contains(peer) == true &&
        chat?['announcements'] != true &&
        chat!.role(peer) != 'visitor' &&
        chat.role(_core.me.id) != 'visitor' &&
        _core.canCall(c) &&
        !c!.conflict &&
        (online
            ? _core.rtc.allowed(peer) &&
                  _core.mobile.paired(peer) &&
                  (ongoing || _core.rtc.available(peer))
            : !_core.state.settings.relayOnly &&
                  !_core.state.settings.nearbyOff &&
                  (ongoing ||
                      _groupLocal(_core.neighborOf(peer, null)?.medium)));
  }

  bool _canMove(_Room r, String peer) =>
      !_core.state.settings.relayOnly &&
      !_core.state.settings.nearbyOff &&
      r.configs[peer] != null &&
      r.routeApproved(peer) &&
      identical(r.configs[peer], _core.rtc.options(peer)) &&
      _core.rtc._allowsWifi(peer);

  bool _adaptive(_Room r, String peer) =>
      r.routes.containsKey(peer) && _canMove(r, peer);

  bool _valid(_Room r) =>
      identical(r, _room) &&
      r.peers.every(
        (p) =>
            eligible(r.group, p, online: r.online, ongoing: true) &&
            (!r.online ||
                (identical(_core.rtc.options(p), r.configs[p]) &&
                    (!r.joined || r.routeApproved(p)))) &&
            _core.contactOf(p)?.ik == r.identities[p],
      );
  void _report(String code) {
    problem = code;
    notifyListeners();
  }

  Future<void> _send(
    _Room r,
    String peer,
    String action, [
    Map<String, Object?> data = const {},
  ]) async {
    final moving = _adaptive(r, peer);
    if (moving && (action == 'leave' || action == 'remove')) {
      // A disappearing neighbor may still be listed. These controls are
      // idempotent and bound to the exact room and roster on both paths.
      await Future.wait([
        _signalOn(r, peer, action, data, false),
        _signalOn(r, peer, action, data, true),
      ]);
      return;
    }
    final net =
        action == 'ice' ||
        (moving && action != 'join' && action != 'invite'
            ? !eligible(r.group, peer) ||
                  (r.links[peer]?.open == true &&
                      !r.routes[peer]!.local.fresh(r.clock.elapsedMilliseconds))
            : r.online);
    await _signalOn(r, peer, action, data, net);
  }

  Future<void> _signalOn(
    _Room r,
    String peer,
    String action,
    Map<String, Object?> data,
    bool net,
  ) async {
    if (!eligible(r.group, peer, online: net) ||
        _core.contactOf(peer)?.ik != r.identities[peer]) {
      return;
    }
    final c = _core.contactOf(peer)!;
    try {
      final body = {
        't': net ? 'gcNet1' : 'gc1',
        if (net != r.online) 'originNet': r.online,
        if (action == 'join' && _canMove(r, peer)) 'move': 1,
        'a': action,
        'g': r.group,
        'id': r.id,
        'ts': action == 'invite' ? r.invitedAt + (r.addedAt ?? 0) : now(),
        'members': [...r.members],
        'video': r.video,
        ...data,
      };
      if (net) {
        await _core.mobile._post(
          peer,
          body,
          needed: () =>
              identical(_core.contactOf(peer), c) &&
              identical(_core.rtc.options(peer), r.configs[peer]) &&
              (r.online || _canMove(r, peer)) &&
              (const {'leave', 'no', 'stop', 'remove'}.contains(action) ||
                  (_valid(r) && r.peers.contains(peer))),
        );
        return;
      }
      final sealed = await _core._sealFor(c, utf8(jsonEncode(body)));
      if (!identical(_core.contactOf(peer), c) ||
          !eligible(r.group, peer) ||
          (r.online && !_canMove(r, peer)) ||
          (action != 'leave' &&
              action != 'stop' &&
              action != 'no' &&
              !identical(r, _room))) {
        return;
      }
      await _core.mesh.sendApp(
        _core.neighborOf(peer, null)!.node,
        concat([
          Uint8List.fromList([typingTag]),
          sealed,
        ]),
      );
    } catch (e) {
      diagLog('group signaling failed ${e.runtimeType}');
    }
  }

  void _all(_Room r, String action, [Map<String, Object?> data = const {}]) {
    for (final p in r.peers) {
      fire(_send(r, p, action, data));
    }
  }

  void _joinKey(_Room r, String peer, {bool retry = false}) {
    final key = r.sent.putIfAbsent(peer, () => random(32));
    fire(_send(r, peer, 'join', {'key': b64(key),
      if (r.online && r.directApproved.contains(peer)) 'onionGroup': 1,
      if (r.online && _core.privateOnlineCalls) 'onionOnly241': 1,
      if (retry) 'retry': true}));
  }

  void _notice(int remaining) {
    final bridge = _core.mesh;
    if (bridge is MeshBridge && Platform.isAndroid) {
      fire(bridge.groupNotice(remaining));
    }
  }

  void _refreshNotice() {
    final r = _room;
    if (r == null || r.host || r.joining || r.joined) return;
    final chat = _core.chatOf(r.group);
    if (chat == null ||
        chat.vaultHidden ||
        const {'off', 'mentions'}.contains(chat.alertMode)) {
      return;
    }
    final left = r.invitationBudget - r.clock.elapsedMilliseconds;
    if (left > 0 && _valid(r)) _notice(left);
  }

  bool _awaitingProof(_Room r, String peer, int ms) {
    final pending = r.challenges[peer];
    final last = r.last[peer] ?? 0;
    // Preserve the first authenticated challenge's round-trip window after
    // an outage. Even repeated challenges cannot extend the hard deadline.
    return pending != null && ms - pending.at <= 12000 && ms - last <= 24000;
  }

  bool _expired(_Room r) {
    if (!identical(_room, r)) return true;
    if (r.live || r.clock.elapsedMilliseconds < r.invitationBudget) {
      return false;
    }
    _leave(reason: !r.host && !r.joined ? 'missed' : 'noanswer');
    _report('gcDisconnected');
    return true;
  }

  void _open(_Room r) {
    problem = null;
    for (final peer in r.peers) {
      r.configs[peer] = _core.rtc.options(peer);
      r.identities[peer] = _core.contactOf(peer)?.ik;
    }
    _room = r;
    r.player.onVoice = (index) {
      if (!identical(_room, r) || away || index < 0 || index >= r.members.length) return;
      final peer = r.members[index];
      if (!r.peers.contains(peer)) return;
      final highlight = !speaking(peer);
      r.speakingUntil[peer] = r.clock.elapsedMilliseconds + 550;
      if (r.speechExpiry == null) _expireSpeech(r);
      if (highlight) notifyListeners();
    };
    _refreshNotice();
    r.invitationTimer = Timer(
      Duration(
        milliseconds: max(0, r.invitationBudget - r.clock.elapsedMilliseconds),
      ),
      () {
        _expired(r);
      },
    );
    r.timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!identical(_room, r)) return;
      if (r.addedAt != null && r.ready(r.members.last)) r.addedAt = null;
      if (r.addedAt != null &&
          r.host &&
          r.peers.contains(r.members.last) &&
          r.clock.elapsedMilliseconds - r.addedAt! > 40000) {
        removeParticipant(r.members.last);
      }
      if (!identical(_room, r)) return;
      if (!_valid(r) ||
          (!r.live && r.clock.elapsedMilliseconds >= r.invitationBudget)) {
        _leave(
          reason: !r.host && !r.joined
              ? 'missed'
              : r.live
              ? 'lost'
              : 'noanswer',
        );
        _report('gcDisconnected');
        return;
      }
      if (r.live) {
        final ms = r.clock.elapsedMilliseconds;
        _checkGroupMic(r);
        if (!identical(_room, r)) return;
        // Audio and keepalives must not prolong a frozen video frame.
        final stale = r.videoAt.keys
            .where((id) => ms - r.videoAt[id]! >= 6000)
            .toList();
        for (final id in stale) {
          // After expiry, reject frames older than authenticated progress
          // from this sender. During live video allow cross-stream jitter.
          // Progress before expiry cannot prove that the stream resumed.
          for (final stream in [0, 2]) {
            final progress = r.seq['$id/$stream'] ?? -1;
            if (progress > (r.seq['$id/1'] ?? -1)) r.seq['$id/1'] = progress;
          }
          r.awaitingProgress.add(id);
          r.videoAt.remove(id);
          r.frames.remove(id);
        }
        if (stale.isNotEmpty) notifyListeners();
        if (!identical(_room, r)) return;
        final expired = r.peers
            .where(
              (p) =>
                  (r.addedAt == null ||
                      p != r.members.last ||
                      ms - r.addedAt! > 45000) &&
                  ms - (r.last[p] ?? 0) >
                      (r.online || _adaptive(r, p) ? 65000 : 12000) &&
                  // A fresh challenge gets a bounded grace period. Repeated
                  // stale frames cannot keep a participant alive indefinitely.
                  !_awaitingProof(r, p, ms),
            )
            .toList();
        if (expired.isNotEmpty) {
          stopRecording();
          _clearProposal(r);
          for (final p in expired) {
            if (r.host) _all(r, 'remove', {'peer': p});
            r.diagnostics.link(r.members.indexOf(p), false);
            r.drop(p);
          }
          if (r.peers.isEmpty) {
            _leave(reason: 'lost');
            _report('gcDisconnected');
            return;
          }
          _changed(r);
        }
      }
      if (!r.joined) return;
      for (final peer in r.peers.toList()) {
        if (!r.received.containsKey(peer)) continue;
        final routes = r.routes[peer];
        if (routes != null && !_canMove(r, peer)) {
          r.routes.remove(peer);
          if (!r.online) r.links.remove(peer)?.close();
          _changed(r);
        }
        if (r.online || _adaptive(r, peer)) _checkLink(r, peer);
        if (r.live && _adaptive(r, peer)) _probe(r, peer);
        // A local proof can expire without a transport callback.
        if (r.started != null) {
          r.diagnostics.link(r.members.indexOf(peer), r.ready(peer));
        }
      }
      if (r.addedAt != null &&
          r.host &&
          r.peers.contains(r.members.last) &&
          !r.ready(r.members.last)) {
        fire(_send(r, r.members.last, 'invite'));
        for (final p in r.peers.where((p) => p != r.members.last)) {
          fire(_send(r, p, 'expand', {'proposal': r.extensionId}));
        }
      }
      if (r.live && r.members.length == 4 && !r.complete) {
        for (final peer in r.peers.where((p) => !r.received.containsKey(p))) {
          _joinKey(r, peer, retry: true);
        }
      }
      if (r.live) {
        // Camera-off also refreshes peer liveness. Repeat it in place of
        // the keepalive so a lost stop signal heals after reconnection.
        final cameraOff = r.video && r.cameraTimer == null;
        _broadcast(r, cameraOff ? 3 : 2, Uint8List(0));
      } else {
        for (final peer in r.peers) {
          if (!r.received.containsKey(peer)) {
            if (r.host) fire(_send(r, peer, 'invite'));
            _joinKey(r, peer, retry: true);
          }
        }
      }
    });
    notifyListeners();
  }

  Future<void> start(
    String group,
    List<String> others,
    bool video, {
    bool online = false,
  }) async {
    if (busy ||
        _core.state.call != null ||
        !_core.audio.supported() ||
        others.length < 2 ||
        others.length > 3 ||
        others.toSet().length != others.length ||
        !others.every((p) => eligible(group, p, online: online))) {
      throw RipploError('gcUnavailable');
    }
    final me = _core.me.id;
    final r = _Room(group, hex(random(8)), [me, ...others], video, me, online);
    _open(r);
    await accept();
  }

  Future<void> accept() async {
    final r = _room;
    if (r == null || r.joining || r.joined || _expired(r)) return;
    if (!r.host) _notice(0);
    r.joining = true;
    try {
      if (r.online) {
        final peers = r.peers.toList();
        final approved = await _core.rtc._approve(peers);
        if (_expired(r)) return;
        if (!approved || !_valid(r) || !listEquals(peers, r.peers.toList())) {
          leave();
          return;
        }
        r.directApproved.addAll(
          peers.where((p) => r.configs[p]?.direct == true),
        );
      }
      await (_core.audio.ensureMic ?? _core._ensureMic)()
          .timeout(const Duration(seconds: 45));
      if (_expired(r)) return;
      if (!_valid(r)) throw StateError('route');
      final mic = await _core.audio.create().then((audio) {
        if (!identical(_room, r)) audio.stop();
        return audio;
      }).timeout(const Duration(seconds: 12));
      if (!identical(_room, r)) return;
      if (_expired(r) || !_valid(r)) {
        mic.stop();
        if (_room == r) leave();
        return;
      }
      r.audio = mic;
      if (mic is OpusCallAudio) {
        mic.onRouteChanged = () {
          if (identical(_room, r)) fire(routeAudio());
        };
        mic.onSystemEnd = () {
          if (_room == r) leave();
        };
      }
      await mic.start((frames) {
        if (!away && !r.muted && r.live && _valid(r)) {
          _broadcast(r, 0, packFrames(frames));
        }
      }).timeout(const Duration(seconds: 12));
      if (_expired(r) || !_valid(r)) {
        if (_room == r) leave();
        return;
      }
      r.joined = true;
      if (mic is OpusCallAudio) fire(routeAudio());
      if (r.host) _all(r, 'invite');
      for (final p in r.peers) {
        _joinKey(r, p);
      }
      _changed(r);
    } catch (e) {
      if (_room == r) {
        _leave(reason: 'mic');
        _report('err_call_mic');
      }
    } finally {
      r.joining = false;
    }
  }

  void _changed(_Room r) {
    if (r.live && r.started == null) {
      r.started = r.clock.elapsedMilliseconds;
      for (final p in r.peers) {
        r.last[p] = r.started!;
      }
      if (r.host && r.video) fire(camera());
    }
    if (r.started != null && identical(_room, r)) {
      for (final peer in r.peers) {
        r.diagnostics.link(r.members.indexOf(peer), r.ready(peer));
      }
    }
    notifyListeners();
  }

  void signal(String from, Map m, {bool online = false}) {
    final group = m['g'], id = m['id'], members = m['members'], ts = m['ts'];
    var action = m['a'];
    final self = _core.me.id;
    if (group is! String ||
        id is! String ||
        !RegExp(r'^[a-f0-9]{16}$').hasMatch(id) ||
        ts is! int ||
        (now() - ts).abs() > 45000 ||
        members is! List ||
        members.length < 3 ||
        members.length > 4 ||
        members.toSet().length != members.length ||
        !members.contains(self) ||
        !members.contains(from) ||
        !members.every((v) => v is String) ||
        !eligible(
          group,
          from,
          online: online,
          // A verified leave can arrive after the link-down event.
          // Only waive reachability, never membership or identity checks.
          ongoing: action == 'leave' || (online && _room != null),
        )) {
      return;
    }
    final r = _room;
    // Cross-transport control is scoped to an existing, mutually negotiated
    // session. Never create or cancel an invitation from a migration packet.
    if (m.containsKey('originNet')) {
      if (r == null ||
          r.id != id ||
          r.group != group ||
          r.online == online ||
          m['originNet'] != r.online ||
          !r.joined ||
          !_valid(r) ||
          !_adaptive(r, from) ||
          !r.peers.contains(from) ||
          !const {
            'ice',
            'leave',
            'remove',
            'expand',
            'propose',
            'admit',
            'refuse',
            'no',
            'ask',
            'go',
            'stop',
            'yes',
          }.contains(action)) {
        return;
      }
    } else if (r == null ||
        r.id != id ||
        r.group != group ||
        r.online != online) {
      // Only a verified initiator can revoke a not-yet-seen invitation.
      final key = (group, from, id, online);
      final time = now();
      _cancelled.removeWhere((_, until) => until <= time);
      _declined.removeWhere((_, until) => until <= time);
      final roster = jsonEncode(members);
      final video = m['video'] == true;
      if (action == 'leave' && members.first != from) {
        _declined[(group, id, online, video, roster, from)] = time + 90000;
        if (_declined.length > 128) _declined.remove(_declined.keys.first);
        return;
      }
      if (action == 'leave' && members.first == from) {
        _cancelled[key] = time + 90000;
        if (_cancelled.length > 128) _cancelled.remove(_cancelled.keys.first);
        return;
      }
      if (r != null) return;
      // A guest may go offline immediately after declining. Still check
      // membership, identity and consent, but require a live route only
      // for participants who will actually join this exact invitation.
      bool declined(String peer) =>
          peer != from &&
          _declined.containsKey((group, id, online, video, roster, peer));
      final budget = 40000 - max<int>(0, time - ts);
      if (action != 'invite' ||
          budget <= 0 ||
          _cancelled.containsKey(key) ||
          members.first != from ||
          _old.contains(id) ||
          busy ||
          _core.state.call != null ||
          !_core.audio.supported() ||
          !members.every(
            (p) =>
                p == self ||
                (p is String &&
                    eligible(group, p, online: online, ongoing: declined(p))),
          )) {
        return;
      }
      final room = _Room(
        group,
        id,
        List<String>.from(members),
        video,
        self,
        online,
      )..invitationBudget = budget;
      for (final peer in room.peers.toList()) {
        if (declined(peer)) {
          room.drop(peer);
        }
      }
      _open(room);
      return;
    }

    if (action == 'expand' &&
        r.id == id &&
        group == r.group &&
        from == r.members.first &&
        r.members.length == 3 &&
        members.length == 4 &&
        listEquals(members.take(3).toList(), r.members) &&
        r.joined &&
        r.peers.length == 2 &&
        (m['video'] == true) == r.video) {
      final extra = members.last as String;
      if (!approvedAddition ||
          extra != candidate ||
          r.proposal != m['proposal']) {
        return;
      }
      if (!eligible(r.group, extra, online: r.online)) {
        leave();
        return;
      }
      _append(r, extra);
      return;
    }
    if (id != r.id ||
        group != r.group ||
        !r.peers.contains(from) ||
        !listEquals(members, r.members) ||
        r.video != (m['video'] == true)) {
      return;
    }
    if (action == 'propose' || action == 'admit' || action == 'refuse') {
      _admission(r, from, m);
      return;
    }
    if (action == 'remove' && from == r.members.first && m['peer'] is String) {
      final target = m['peer'] as String;
      if (target == r.self) {
        leave();
        return;
      }
      if (!r.peers.contains(target) || target == from) return;
      from = target;
      action = 'leave';
    }
    if (action == 'leave') {
      stopRecording();
      _clearProposal(r);
      r.drop(from);
      // A fellow invitee declining is not a cancellation by the host.
      if ((!r.joined && from == r.members.first) || r.peers.isEmpty) {
        _leave(
          reason: r.started != null
              ? 'ended'
              : !r.joined
              ? 'missed'
              : r.host
              ? 'declined'
              : 'cancelled',
        );
      } else {
        _changed(r);
      }
      return;
    }
    if (!r.joined || !_valid(r)) return;
    if (online && action == 'ice') {
      _ice(r, from, m);
      return;
    }
    if (action == 'join') {
      if (r.received.containsKey(from)) {
        if (m['retry'] == true) _joinKey(r, from);
        return;
      }
      try {
        final key = unb64(m['key'] as String);
        if (key.length != 32) return;
        r.received[from] = key;
        if (online && m['onionGroup'] == 1 && r.directApproved.contains(from)) {
          r.onionPeers.add(from);
          if (m['onionOnly241'] == 1) r.onionOnlyPeers.add(from);
        }
        if (m['move'] == 1 && _canMove(r, from)) {
          r.routes[from] = _GroupRoutes();
        }
      } catch (_) {
        return;
      }
      _joinKey(r, from);
      if (online || _adaptive(r, from)) _checkLink(r, from);
      _changed(r);
      return;
    }
    final token = m['vote'];
    if (!r.live ||
        token is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(token) ||
        r.finished.contains(token)) {
      return;
    }
    if (action == 'stop' && from == r.members.first || action == 'no') {
      r.finished.add(token);
      if (r.request == token) stopRecording();
    } else if (action == 'ask' &&
        !away && !r.listenOnly &&
        candidate == null &&
        r.complete &&
        from == r.members.first &&
        r.request == null &&
        r.peers.length == r.members.length - 1 &&
        CallArchive.days.contains(m['days'])) {
      r.keep = m['days'] as int;
      _ask(r, token);
    } else if (action == 'go' &&
        from == r.members.first &&
        approved &&
        r.request == token) {
      r.announced = true;
      notifyListeners();
    } else if (action == 'yes' && r.host && r.request == token) {
      // Receiving consent must never start capture.
      if (r.votes.add(from)) notifyListeners();
    }
  }

  void _ask(_Room r, String token) {
    r.request = token;
    r.deadline = Timer(const Duration(seconds: 30), () {
      // Even a local yes must expire if the host's decision never arrives.
      if (_room == r && r.request == token && !r.announced) stopRecording();
    });
    notifyListeners();
  }

  int get retention => _room?.keep ?? 7;
  void requestRecording(int days) {
    final r = _room;
    if (r == null || r.listenOnly ||
        !r.live ||
        !r.host ||
        !r.complete ||
        requested ||
        archive == null ||
        !CallArchive.days.contains(days) ||
        r.peers.length != r.members.length - 1 ||
        !_valid(r)) {
      return;
    }
    final token = hex(random(16));
    r.keep = days;
    r.votes.add(r.self);
    _ask(r, token);
    _all(r, 'ask', {'vote': token, 'days': days});
  }

  void agree() {
    final r = _room;
    if (r == null || r.host || !requested || !_valid(r) || !r.live) return;
    r.votes.add(r.self);
    fire(_send(r, r.members.first, 'yes', {'vote': r.request}));
    notifyListeners();
  }

  bool _readyToRecord(_Room r, String token) =>
      r.host &&
      r.live &&
      r.complete &&
      r.request == token &&
      r.deadline?.isActive == true &&
      r.candidate == null &&
      r.peers.isNotEmpty &&
      r.peers.length == r.members.length - 1 &&
      r.members.every(r.votes.contains) &&
      r.writer == null &&
      !r.announced &&
      archive != null &&
      _valid(r);

  // Bind the button to this exact request, including its retention and roster.
  String? get manualRecordingRequest {
    final r = _room, token = r?.request;
    if (r == null || token == null || r.starting || !_readyToRecord(r, token)) {
      return null;
    }
    return token;
  }

  Future<void> startRecording(String token) async {
    final r = _room;
    if (r == null || manualRecordingRequest != token) return;
    r.starting = true;
    notifyListeners();
    try {
      final w = await archive!.begin(r.group, r.keep);
      if (!_readyToRecord(r, token)) {
        await w.finish();
        return;
      }
      r.clips.add(w.id);
      r.writer = w;
      r.announced = true;
      _all(r, 'go', {'vote': token});
      r.deadline?.cancel();
      notifyListeners();
    } catch (e) {
      if (_room == r && r.request == token) {
        stopRecording();
        _report('gcArchiveError');
      }
    } finally {
      r.starting = false;
      if (_room == r) notifyListeners();
    }
  }

  void stopRecording() {
    final r = _room, token = r?.request;
    if (r == null || token == null) return;
    r.finished.add(token);
    r.request = null;
    r.announced = false;
    r.deadline?.cancel();
    r.votes.clear();
    final w = r.writer;
    r.writer = null;
    if (w != null) {
      fire(
        w.finish().catchError((Object e) {
          _report('gcArchiveError');
        }),
      );
    }
    _all(r, r.host ? 'stop' : 'no', {'vote': token});
    notifyListeners();
  }

  void _save(_Room r, String source, int kind, Uint8List bytes) {
    if (r.writer == null || kind > 1 || !_valid(r)) return;
    try {
      r.writer!.add(r.members.indexOf(source), kind == 1, bytes);
    } catch (e) {
      stopRecording();
      _report('gcArchiveError');
    }
  }

  void _broadcast(_Room r, int kind, Uint8List data) {
    if (!_valid(r) || !r.live || ((away || r.listenOnly) && kind < 2)) return;
    final id = unhex(r.id);
    final seq = r.serial++;
    _save(r, r.self, kind, data);
    // Authenticated monotonic media time. Legacy decoders skip this area.
    final token = Uint8List(16);
    ByteData.sublistView(token)
      ..setUint32(0, 0x4d534701)
      ..setUint64(4, r.clock.elapsedMilliseconds);
    final plain = concat([
      Uint8List.fromList([kind]),
      token,
      data,
    ]);
    // The local JPEG is identical for every slow peer. Share only this
    // broadcast's compression work; sealing still happens per recipient.
    Future<Uint8List?>? reduced;
    Future<Uint8List?> compact() => reduced ??= _camera.compact(data);
    // Bound each peer independently. A blocked write must not stall others.
    for (final peer in r.peers.where(r.ready)) {
      // A slow write on the retired path must not block the first media
      // batch on its replacement. Keep at most one per stream and route.
      final slot = (
        peer,
        kind,
        _adaptive(r, peer) ? _core.neighborOf(peer, null)?.medium : null,
        r.links[peer]?.revision ?? 0,
      );
      if (!r.pending.add(slot)) continue;
      fire(
        _frame(
          r,
          peer,
          id,
          seq,
          plain,
          compact: kind == 1 ? compact : null,
        ).whenComplete(() => r.pending.remove(slot)),
      );
    }
  }

  void _clockProof(_Room r, String peer, int kind, Uint8List nonce) {
    if (!_valid(r) || !r.live || !r.ready(peer)) return;
    final data = Uint8List(33)..[0] = kind;
    ByteData.sublistView(data)
      ..setUint32(1, 0x4d534701)
      ..setUint64(5, r.clock.elapsedMilliseconds);
    data.setRange(17, 33, nonce);
    fire(_frame(r, peer, unhex(r.id), r.serial++, data));
  }

  // A local write can complete just before Android reports the route
  // vanished. Retry only the last sealed audio batch, with its original
  // sequence, over an already authorized and open backup channel.
  void _lostHop(String node) {
    final r = _room;
    if (r == null || !r.live || !_valid(r)) return;
    final ms = r.clock.elapsedMilliseconds;
    for (final peer in r.peers) {
      final routes = r.routes[peer];
      if (routes == null || routes.node != node) continue;
      final batch = routes.lastLocalAudio;
      routes.observe(null, null);
      final link = r.links[peer];
      if (batch != null &&
          ms - batch.at <= 250 &&
          _adaptive(r, peer) &&
          link != null &&
          link.open) {
        fire(link.send(batch.packet));
      }
    }
  }

  void _probe(_Room r, String peer) {
    final routes = r.routes[peer]!;
    final hop = _core.neighborOf(peer, null);
    routes.observe(hop?.node, hop?.medium);
    for (final net in [false, true]) {
      if (net ? r.links[peer]?.open != true : !_groupLocal(hop?.medium)) {
        continue;
      }
      final path = net ? routes.net : routes.local;
      final ms = r.clock.elapsedMilliseconds;
      // Keep local failover fast. Only thin the healthy standby channel.
      if (net &&
          routes.local.fresh(ms) &&
          path.fresh(ms) &&
          !routes.needsBackup(ms) &&
          ms >= routes.overlapUntil &&
          ms - path.issued < 3500) {
        continue;
      }
      path.issued = ms;
      final nonce = path.challenge = random(16);
      _routePacket(r, peer, net, 6, nonce);
    }
  }

  void _routePacket(_Room r, String peer, bool net, int kind, Uint8List nonce) {
    final data = Uint8List(18)
      ..[0] = kind
      ..[1] = net ? 1 : 0
      ..setRange(2, 18, nonce);
    fire(_frame(r, peer, unhex(r.id), r.serial++, data, viaNet: net));
  }

  void _routeProof(
    _Room r,
    String peer,
    bool net,
    int kind,
    int seq,
    Uint8List nonce,
  ) {
    final routes = r.routes[peer]!;
    final hop = _core.neighborOf(peer, null);
    routes.observe(hop?.node, hop?.medium);
    final path = net ? routes.net : routes.local;
    final ms = r.clock.elapsedMilliseconds;
    if (kind == 6) {
      if (seq <= path.requestSeq || ms - path.answered < 500) return;
      path.requestSeq = seq;
      path.answered = ms;
      _routePacket(r, peer, net, 7, nonce);
      return;
    }
    if (path.challenge == null ||
        ms - path.issued > 2000 ||
        !equal(path.challenge!, nonce)) {
      return;
    }
    final ready = r.ready(peer);
    // Keep using the established channel through the first seconds of
    // local connectivity. Both copies carry exactly the same sealed frame.
    if (!net && !path.fresh(ms)) routes.overlapUntil = ms + 3000;
    path.challenge = null;
    path.roundTrip = ms - path.issued;
    if (r.started != null && !away && (!net || !routes.local.fresh(ms))) {
      r.diagnostics.roundTrip(path.roundTrip);
    }
    path.confirmed = ms;
    r.last[peer] = ms;
    if (ready != r.ready(peer)) _changed(r);
  }

  Future<void> _frame(
    _Room r,
    String peer,
    Uint8List id,
    int seq,
    Uint8List data, {
    bool? viaNet,
    Future<Uint8List?> Function()? compact,
  }) async {
    final generation = r.mediaGeneration;
    final epoch = approved && r.announced ? r.request : null;
    try {
      // Keep local camera quality unchanged for the other participants.
      // Pace thumbnail-sized JPEGs only on slow Bluetooth paths.
      final medium = _core.neighborOf(peer, null)?.medium;
      final move = _adaptive(r, peer) ? r.routes[peer] : null;
      final at = r.clock.elapsedMilliseconds;
      final netVideo =
          r.links[peer]?.open == true &&
          (move == null
              ? r.online
              : !move.local.fresh(at) && move.net.fresh(at));
      // Slow participants get fewer pictures, never fewer voice frames.
      // Scope throttling to fresh route measurements, not historical RTT.
      var compactVideo = data.first == 1 && r.links[peer]?.onion != null && netVideo;
      if (compactVideo && move == null) {
        if (at < (r.nextPicture[peer] ?? 0)) return;
        r.nextPicture[peer] = at + 300;
      }
      if (data.first == 1 && move != null) {
        final path = netVideo ? move.net : move.local;
        compactVideo = compactVideo || (path.fresh(at) && path.roundTrip >= 700);
        if (path.fresh(at) && path.roundTrip >= 350) {
          if (at < (r.nextPicture[peer] ?? 0)) return;
          r.nextPicture[peer] = at + (path.roundTrip >= 1200 ? 700 :
              path.roundTrip >= 700 ? 450 : 280);
        } else {
          r.nextPicture.remove(peer);
        }
      }
      if (data.first == 1 && (compactVideo || (isCallBluetooth(medium) && !netVideo))) {
        if (at - (r.compactAt[peer] ?? -2000) <
            (netVideo ? 300 : medium == 'ble' ? 1000 : 400)) {
          return;
        }
        r.compactAt[peer] = at;
        if (_core.mesh.isNative && data.length > 1800) {
          final camera = r.cameraTimer;
          final small = await (compact?.call() ?? _camera.compact(Uint8List.sublistView(data, 17)));
          if (!_valid(r) ||
              !r.peers.contains(peer) ||
              away || camera == null || !identical(camera, r.cameraTimer) ||
              small == null ||
              !isVideoImage(small)) {
            return;
          }
          data = concat([Uint8List.sublistView(data, 0, 17), small]);
        }
      }
      // Signal the local retry budget in the authenticated reserved tail.
      // Never mutate the shared broadcast buffer for another participant.
      if (data.first == 0 && move != null && data.length >= 17) {
        data = Uint8List.fromList(data);
        // Budget for the second path as well as the local ACK. A small
        // probe may underestimate the transit time of full speech packets.
        final dual = move.local.fresh(at) && r.links[peer]?.open == true;
        final transit = max(
          move.net.roundTrip ~/ 2,
          move.retryMs >= 150 ? 235 : 210,
        );
        data[15] = dual ? transit.clamp(0, 245) : 0;
        data[16] = dual ? min(255, move.retryMs) : 0;
      }
      // Preserve timing and ACK fields. Only tag media produced in the
      // active, unanimously approved recording epoch.
      if (epoch != null &&
          epoch == r.request &&
          approved &&
          r.announced &&
          data.first <= 3 &&
          ByteData.sublistView(data).getUint32(1) == 0x4d534701) {
        data = concat([data, unhex(epoch)]);
        data[4] = 2;
      }
      final bytes = await sealFrame(
        importCallKey(r.sent[peer]!),
        id,
        0,
        seq,
        data,
      );
      if (!_valid(r) || !r.peers.contains(peer)) return;
      if (data.first < 2 && (r.mediaGeneration != generation || r.listenOnly || away)) return;
      final packet = concat([
        Uint8List.fromList([_groupTag]),
        bytes,
      ]);
      final hop = _core.neighborOf(peer, null);
      final link = r.links[peer];
      final routes = _adaptive(r, peer) ? r.routes[peer] : null;
      final ms = r.clock.elapsedMilliseconds;
      final local = hop != null && _groupLocal(hop.medium);
      routes?.observe(hop?.node, hop?.medium);
      final useLocal = viaNet != null
          ? !viaNet
          : routes == null
          ? !r.online
          : local &&
                (routes.local.fresh(ms) ||
                    link?.open != true ||
                    !routes.net.fresh(ms));
      if (useLocal && local && data.first == 0) routes?.sentAudio(seq, ms);
      if (useLocal && local && data.first == 1) routes?.sentVideo(seq, ms);
      if (data.first == 3) routes?.waitingSince = null;
      final useNet =
          viaNet ??
          (routes == null
              ? r.online
              : !local ||
                    !routes.local.fresh(ms) ||
                    ms < routes.overlapUntil ||
                    (data.first == 0 && routes.audioBackup(ms)) ||
                    (data.first == 1 && routes.needsBackup(ms)));
      if (viaNet != null && routes == null) return;
      final writes = <Future<void>>[];
      if (useNet && link != null && link.open) {
        writes.add(link.send(packet).then<void>((_) {}));
      }
      if (useLocal && local) {
        var retried = false;
        bool claimAudio() {
          if (routes == null ||
              retried ||
              routes.audioSent[seq] != ms ||
              r.clock.elapsedMilliseconds - ms > 325) {
            return false;
          }
          retried = true;
          if (routes.lastLocalAudio?.seq == seq) routes.lastLocalAudio = null;
          return true;
        }

        if (routes != null && data.first == 0) {
          routes.lastLocalAudio = useNet
              ? null
              : (at: ms, seq: seq, packet: packet);
          // Cover silent media loss before the route timeout. Never open a
          // connection for a retry or re-encrypt with another sequence.
          if (!useNet && link != null && link.open) {
            // The receiver caps playout at 465 ms. Reserve transit time
            // and timer jitter even when local ACKs take up to 300 ms.
            final retry = groupAudioRetry(routes.retryMs, data[15]);
            Timer(Duration(milliseconds: retry), () {
              if (!_valid(r) ||
                  !r.peers.contains(peer) ||
                  !_adaptive(r, peer) ||
                  r.links[peer] != link ||
                  !link.open ||
                  !claimAudio()) {
                return;
              }
              fire(link.send(packet));
            });
          }
        }
        writes.add(
          _core.mesh.sendApp(hop.node, packet).catchError((Object error) async {
            // The native writer can reject a dead path before neighbor-down.
            // Reuse the sealed frame, including its replay sequence.
            if (viaNet != null ||
                useNet ||
                routes == null ||
                !_valid(r) ||
                !_adaptive(r, peer) ||
                !r.peers.contains(peer)) {
              return;
            }
            final backup = r.links[peer];
            if (backup != null &&
                backup.open &&
                (data.first != 0 || claimAudio())) {
              await backup.send(packet);
            }
          }),
        );
      }
      await Future.wait(writes).timeout(const Duration(seconds: 2));
    } catch (e) {
      diagLog('group frame failed ${e.runtimeType}');
    }
  }

  Future<void> media(
    String from,
    Uint8List bytes, {
    bool online = false,
  }) async {
    final r = _room;
    if (r == null ||
        !r.live ||
        !_valid(r) ||
        bytes.isEmpty ||
        bytes.first != _groupTag ||
        bytes.length < 47 ||
        bytes.length > 61000) {
      return;
    }
    final peer = online
        ? (r.peers.contains(from) ? from : null)
        : r.peers.where((p) {
            final hop = _core.neighborOf(p, null);
            return hop != null && _groupLocal(hop.medium) && hop.node == from;
          }).firstOrNull;
    if (peer == null || (online != r.online && !_adaptive(r, peer))) return;
    try {
      final frame = await openFrame(
        importCallKey(r.received[peer]!),
        unhex(r.id),
        0,
        Uint8List.sublistView(bytes, 1),
      );
      if (!_valid(r) || !r.peers.contains(peer) || frame.plain.length < 17) {
        return;
      }
      if (online != r.online && !_adaptive(r, peer)) return;
      String? vote;
      var plain = frame.plain;
      if (ByteData.sublistView(plain).getUint32(1) == 0x4d534702) {
        if (plain.length < 33 || plain.first > 3) return;
        vote = hex(Uint8List.sublistView(plain, plain.length - 16));
        plain = Uint8List.sublistView(plain, 0, plain.length - 16);
        plain[4] = 1;
      }
      final kind = plain[0];
      if (!online && _adaptive(r, peer)) {
        final routes = r.routes[peer]!;
        final at = r.clock.elapsedMilliseconds;
        // Acknowledge local receipt even when the internet copy arrived
        // first. The normal replay guard still protects playback.
        if (kind == 9 && plain.length == 18 && plain[1] == 0) {
          routes.acknowledgeAudio(ByteData.sublistView(plain).getUint64(2), at);
          return;
        }
        if (kind == 0 &&
            frame.seq > routes.receivedAudio &&
            at - routes.lastAudioReply >= 35) {
          unpackFrames(Uint8List.sublistView(plain, 17));
          routes.receivedAudio = frame.seq;
          routes.lastAudioReply = at;
          final reply = Uint8List(16);
          ByteData.sublistView(reply).setUint64(0, frame.seq);
          _routePacket(r, peer, false, 9, reply);
        }
        if (!r.video && (kind == 1 || kind == 8)) return;
        if (kind == 8 && plain.length == 18 && plain[1] == 0) {
          routes.acknowledge(ByteData.sublistView(plain).getUint64(2), at);
          return;
        }
        // A duplicate from the local link may arrive after WebRTC won
        // the race. Confirm it without displaying or playing it twice.
        if (kind == 1 &&
            frame.seq > routes.receivedVideo &&
            at - routes.lastVideoReply >= 1400 &&
            isVideoImage(Uint8List.sublistView(plain, 17))) {
          routes.receivedVideo = frame.seq;
          routes.lastVideoReply = at;
          final reply = Uint8List(16);
          ByteData.sublistView(reply).setUint64(0, frame.seq);
          _routePacket(r, peer, false, 8, reply);
        }
      }
      if (kind == 6 || kind == 7) {
        if (plain.length == 18 &&
            plain[1] == (online ? 1 : 0) &&
            _adaptive(r, peer)) {
          _routeProof(
            r,
            peer,
            online,
            kind,
            frame.seq,
            Uint8List.sublistView(plain, 2),
          );
        }
        return;
      }
      // Camera frames and camera-off share one ordered stream. A late
      // image must never overwrite a newer off signal (or vice versa).
      final key = '$peer/${kind == 3 ? 1 : kind}';
      if (kind > 5 || frame.seq <= (r.seq[key] ?? -1)) return;
      final stamp = ByteData.sublistView(plain);
      final ms = r.clock.elapsedMilliseconds;
      final stamped = stamp.getUint32(1) == 0x4d534701;
      if (kind >= 4 && (!stamped || plain.length != 33)) return;
      int? sentAt;
      var transitDelay = 0;
      if (stamped) {
        final sent = stamp.getUint64(5);
        if (sent < 0 || sent > 0xffffffff) return;
        sentAt = sent;
        final offset = ms - sent;
        if (kind == 4) {
          if (ms - (r.answered[peer] ?? -2000) < 1000) return;
          r.answered[peer] = ms;
          r.seq[key] = frame.seq;
          _clockProof(r, peer, 5, Uint8List.sublistView(plain, 17));
          return;
        }
        if (kind == 5) {
          final pending = r.challenges[peer];
          if (pending == null ||
              ms - pending.at > 12000 ||
              !equal(pending.nonce, Uint8List.sublistView(plain, 17))) {
            return;
          }
          r.challenges.remove(peer);
          if (frame.seq <= (r.seq['$peer/1'] ?? -1)) return;
          // Only a response to this room's fresh challenge may raise the
          // baseline. Never render frames queued before that response.
          r.seq[key] = frame.seq;
          for (final stream in [0, 1, 2]) {
            final k = '$peer/$stream';
            r.seq[k] = max(r.seq[k] ?? -1, frame.seq);
          }
          r.clockOffsets[peer] = offset;
          r.last[peer] = ms;
          r.awaitingProgress.remove(peer);
          return;
        }
        final baseline = min(offset, r.clockOffsets[peer] ?? offset);
        r.clockOffsets[peer] = baseline;
        transitDelay = offset - baseline;
        if (kind != 3 && offset - baseline > 2500) {
          final pending = r.challenges[peer];
          if (pending == null || ms - pending.at > 12000) {
            final nonce = random(16);
            r.challenges[peer] = (at: ms, nonce: nonce);
            _clockProof(r, peer, 4, nonce);
          }
          return;
        }
        if (kind != 3) r.challenges.remove(peer);
      }
      // Without audio or presence progress during a complete outage,
      // an unseen delayed image cannot by itself resume video or liveness.
      if (r.awaitingProgress.contains(peer)) {
        if (kind == 1) return;
        if (frame.seq > (r.seq['$peer/1'] ?? -1)) {
          r.awaitingProgress.remove(peer);
          r.seq['$peer/1'] = frame.seq;
        }
      }
      // Hold only dual-path speech briefly so a repaired packet can
      // precede the next local batch. Commit replay state at playout.
      String? route;
      if (kind < 2) {
        final medium = online ? null : _core.neighborOf(peer, null)?.medium;
        route = online
            ? (r.links[peer]?.onion != null ? 'Tor' :
                r.configs[peer]?.direct == true ? 'P2P' : 'TURN')
            : isCallWifi(medium) ? 'Wi-Fi' : isCallBluetooth(medium) ? 'Bluetooth' : null;
        if (route != null) {
          r.mediaPaths.add(route);
          r.incomingRoute[peer] = route;
        }
      }
      if ((away && kind < 2) || (r.listenOnly && kind == 1)) {
        r.seq[key] = frame.seq;
        r.last[peer] = ms;
        return;
      }
      if (kind == 0 && _adaptive(r, peer)) {
        final routes = r.routes[peer]!;
        final queue = routes.pendingAudio;
        final seq = frame.seq;
        if (queue.containsKey(seq) || queue.length >= 12) return;
        final payload = Uint8List.sublistView(plain, 17);
        final batches = unpackFrames(payload);
        queue[seq] = () async {
          if (!_valid(r) ||
              !r.peers.contains(peer) ||
              r.routes[peer] != routes ||
              seq <= (r.seq[key] ?? -1)) {
            return;
          }
          r.seq[key] = seq;
          r.last[peer] = r.clock.elapsedMilliseconds;
          if (away) return;
          r.diagnostics.received(r.members.indexOf(peer), video: false,
              route: route, at: ms, sent: sentAt);
          if (vote != null && vote == r.request) _save(r, peer, kind, payload);
          if (_core.mesh.isNative) {
            await r.player.play(r.members.indexOf(peer), payload);
          } else {
            r.audio!.play(batches);
          }
        };
        // Keep the normal delay on fast links, allowing a late repair
        // before the next batch advances the replay watermark.
        final hold = stamped ? (plain[16] + plain[15] + 10).clamp(95, 465) : 95;
        // The backup already spent part of this budget in transit.
        // Do not wait a second full window after it arrives.
        final remaining = max(0, hold - transitDelay);
        Timer(Duration(milliseconds: remaining), () {
          if (queue.isEmpty) return;
          final first = queue.keys.reduce(min);
          fire(queue.remove(first)!());
        });
        return;
      }
      r.seq[key] = frame.seq;
      r.last[peer] = r.clock.elapsedMilliseconds;
      if ((kind == 2 || kind == 3) &&
          r.announced &&
          vote != r.request &&
          (r.host || peer == r.members.first)) {
        stopRecording();
      }
      if (kind == 2) return;
      final data = Uint8List.sublistView(plain, 17);
      if (kind == 3) {
        r.videoAt.remove(peer);
        if (r.frames.remove(peer) != null) notifyListeners();
        return;
      }
      if (kind == 1) {
        if (!r.video || !isVideoImage(data)) return;
        r.diagnostics.received(r.members.indexOf(peer), video: true,
            route: route, at: ms, sent: sentAt);
        r.videoAt[peer] = r.clock.elapsedMilliseconds;
        r.frames[peer] = data;
        notifyListeners();
      } else {
        final frames = unpackFrames(data);
        r.diagnostics.received(r.members.indexOf(peer), video: false,
            route: route, at: ms, sent: sentAt);
        if (_core.mesh.isNative) {
          await r.player.play(r.members.indexOf(peer), data);
        } else {
          r.audio!.play(frames);
        }
      }
      if (vote != null && vote == r.request) _save(r, peer, kind, data);
    } catch (e) {
      diagLog('group frame rejected ${e.runtimeType}');
    }
  }

  Future<void> addParticipant(String id) async {
    final r = _room;
    if (r == null ||
        r.approvingAddition ||
        !canAdd ||
        r.members.contains(id) ||
        !eligible(r.group, id, online: r.online) ||
        !_valid(r)) {
      return;
    }
    if (r.online) {
      final config = _core.rtc.options(id);
      r.approvingAddition = true;
      try {
        if (!await _core.rtc._approve([id]) ||
            !_valid(r) ||
            !canAdd ||
            !identical(config, _core.rtc.options(id)) ||
            !eligible(r.group, id, online: true)) {
          return;
        }
      } finally {
        r.approvingAddition = false;
      }
    }
    _propose(r, id, hex(random(16)));
    _all(r, 'propose', {'peer': id, 'proposal': r.proposal});
  }

  Future<void> answerAddition(bool yes) async {
    final r = _room;
    final peer = r?.candidate, proposal = r?.proposal;
    if (r == null || proposal == null || peer == null) return;
    final data = {'peer': peer, 'proposal': proposal};
    if (yes && r.online && !r.host && !approvedAddition) {
      if (r.approvingAddition) return;
      r.approvingAddition = true;
      try {
        yes = await _core.rtc._approve([peer]);
        // The proposal can expire or be withdrawn while the dialog is open.
        if (r != _room || proposal != r.proposal || r.candidate != peer) return;
        yes = yes && _valid(r) && _sameCandidate(r, peer);
      } finally {
        r.approvingAddition = false;
      }
    }
    if (!yes) {
      _all(r, 'refuse', data);
      _clearProposal(r);
    } else if (!r.host && !approvedAddition) {
      r.approvals.add(r.self);
      fire(_send(r, r.members.first, 'admit', data));
    }
    notifyListeners();
  }

  void removeParticipant(String id) {
    final r = _room;
    if (r == null || !r.host || !r.peers.contains(id)) return;
    stopRecording();
    _all(r, 'remove', {'peer': id});
    _clearProposal(r);
    r.drop(id);
    if (r.peers.isEmpty) {
      leave();
    } else {
      _changed(r);
    }
  }

  // Only an already joined call may keep playing in the background. PiP
  // has separate, visible controls. Never reopen the camera or unmute on
  // resume, even when an earlier permission prompt finally completes.
  void backgroundAudio() {
    final r = _room;
    if (r == null || r.listenOnly || away) return;
    if (!r.live) {
      leave();
      return;
    }
    r.listenOnly = true;
    r.mediaGeneration++;
    if (!r.muted) {
      r.muted = true;
      r.audio?.setMuted(true);
    }
    r.frames.clear();
    stopRecording();
    if (candidate != null) fire(answerAddition(false));
    if (cameraOn) fire(camera());
    notifyListeners();
  }

  void foregroundAudio() {
    final r = _room;
    if (r != null) r.listenOnly = false;
  }

  void stepOut() {
    final r = _room;
    if (r == null || !live || away || r.opening || candidate != null) return;
    r.mediaGeneration++;
    stopRecording();
    if (!r.muted) mute();
    if (cameraOn) fire(camera());
    r.frames.clear();
    _breakTimer = Timer(const Duration(minutes: 2), leave);
    notifyListeners();
  }

  void rejoin() {
    if (!away) return;
    _breakTimer?.cancel();
    _breakTimer = null;
    notifyListeners();
  }

  bool? get speaker => _room?.speaker;

  CallAudioOutputs outputs() {
    final room = _room;
    final mic = room?.audio;
    return CallAudioOutputs(() {
      if (room == null || !identical(room, _room) || !room.live || away ||
          mic is! OpusCallAudio || !identical(mic, room.audio)) {
        return null;
      }
      return mic.activeVoiceToken;
    }, () => routeAudio(), outputChanges: mic is OpusCallAudio ? mic.outputChanges : null);
  }

  Future<void> routeAudio([bool? on]) async {
    final r = _room;
    final audio = r?.audio;
    if (r == null || !r.joined || audio is! OpusCallAudio) return;
    final ticket = ++r.routeRequest;
    try {
      final value = await audio.speaker(on).timeout(const Duration(seconds: 3));
      if (!identical(_room, r) || ticket != r.routeRequest ||
          value == null || value == r.speaker) {
        return;
      }
      r.speaker = value;
      notifyListeners();
    } catch (_) {
      // The communication device can disappear during the switch.
      if (identical(_room, r) && on != null) fire(routeAudio());
    }
  }

  void _checkGroupMic(_Room r) {
    final audio = r.audio;
    if (audio is! OpusCallAudio || r.repairingMic) return;
    final frames = audio.stats()['frames'];
    if (frames is! int) return;
    r.stalled = !away && !r.muted && frames == r.lastFrames ? r.stalled + 1 : 0;
    r.lastFrames = frames;
    if (r.stalled >= 3) {
      _leave(reason: 'mic');
      _report('err_call_mic');
    } else if (r.stalled == 1) {
      r.repairingMic = true;
      fire(_repairGroupMic(r, audio));
    }
  }

  Future<void> _repairGroupMic(_Room r, OpusCallAudio audio) async {
    try {
      await audio.fallback().timeout(const Duration(seconds: 5));
    } catch (_) {
      if (!identical(_room, r)) return;
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!identical(_room, r)) return;
      try {
        await audio.fallback().timeout(const Duration(seconds: 5));
      } catch (_) {
        if (!identical(_room, r)) return;
        _leave(reason: 'mic');
        _report('err_call_mic');
      }
    } finally {
      r.repairingMic = false;
    }
  }

  void mute() {
    if (away || _room?.listenOnly == true) return;
    final r = _room;
    if (r == null) return;
    r.muted = !r.muted;
    r.audio?.setMuted(r.muted);
    notifyListeners();
  }

  Future<void> camera({bool flip = false}) async {
    final r = _room;
    if (away || r == null || !r.live || !r.video || r.opening) return;
    final generation = r.mediaGeneration;
    bool current() => _valid(r) && !r.listenOnly && generation == r.mediaGeneration;
    r.opening = true;
    try {
      if (cameraOn) {
        r.cameraTimer?.cancel();
        r.cameraTimer = null;
        r.frames.remove(r.self);
        _broadcast(r, 3, Uint8List(0));
        notifyListeners();
        await _camera.stop();
        if (!flip) return;
        r.front = !r.front;
      }
      if (!current()) return;
      if (!await _camera.permission().timeout(const Duration(seconds: 45))) {
        throw StateError('camera permission');
      }
      if (!current()) return;
      try {
        if (!await _camera.start(r.front)) throw StateError('camera');
      } on TimeoutException {
        // Queue stop behind the native start before allowing another tap.
        if (identical(_room, r)) await _camera.stop();
        rethrow;
      }
      if (!current()) {
        await _camera.stop();
        return;
      }
      var lastValid = r.clock.elapsedMilliseconds;
      var nextCapture = 0;
      final localRoom = !r.online && r.peers.isNotEmpty && r.peers.length < 3 &&
          r.peers.every((peer) => isCallWifi(_core.neighborOf(peer, null)?.medium));
      r.cameraTimer = Timer.periodic(Duration(milliseconds: localRoom ? 80 : 100), (
        timer,
      ) async {
        if (r.shooting || !_valid(r)) return;
        final now = r.clock.elapsedMilliseconds;
        if (away) {
          lastValid = now;
          return;
        }
        if (now + 5 < nextCapture) return;
        if (_core.mobile._lowPower) r.diagnostics.reducedForPower();
        nextCapture = now + groupCaptureInterval(
          conserve: _core.mobile._lowPower, complete: r.complete,
          peers: r.peers.length,
          fastLocal: localRoom && r.peers.every((peer) =>
              isCallWifi(_core.neighborOf(peer, null)?.medium) &&
              (r.routes[peer]?.retryMs ?? 55) < 100),
          allSlow: r.peers.isNotEmpty &&
              r.peers.every((peer) => (r.routes[peer]?.retryMs ?? 0) >= 200),
        );
        r.shooting = true;
        try {
          final image = await _camera.next().timeout(
            const Duration(seconds: 4),
          );
          if (!timer.isActive || !_valid(r) || away) return;
          if (image == null || !isVideoImage(image)) {
            // A single empty read between captures is normal.
            if (r.clock.elapsedMilliseconds - lastValid >= 4000) {
              throw StateError('group camera stalled');
            }
          } else {
            lastValid = r.clock.elapsedMilliseconds;
            r.frames[r.self] = image;
            _broadcast(r, 1, image);
            notifyListeners();
          }
        } catch (e) {
          if (!identical(r.cameraTimer, timer) || !identical(_room, r)) return;
          r.diagnostics.cameraFailed();
          timer.cancel();
          r.cameraTimer = null;
          r.frames.remove(r.self);
          _broadcast(r, 3, Uint8List(0));
          r.opening = true;
          try {
            await _camera.stop();
          } catch (error) {
            diagLog('group camera cleanup failed ${error.runtimeType}');
          } finally {
            r.opening = false;
            if (identical(_room, r)) _report('gcCameraError');
          }
        } finally {
          r.shooting = false;
        }
      });
      notifyListeners();
    } catch (e) {
      if (identical(_room, r)) {
        r.diagnostics.cameraFailed();
        _report('gcCameraError');
      }
    } finally {
      r.opening = false;
    }
  }

  void leave() => _leave();

  void _leave({String? reason, bool record = true}) {
    final r = _room;
    if (r == null) return;
    if (!r.host) _notice(0);
    stopRecording();
    _breakTimer?.cancel();
    _breakTimer = null;
    _old.add(r.id);
    if (_old.length > 128) _old.remove(_old.first);
    _clearProposal(r);
    r.invitationTimer?.cancel();
    r.timer?.cancel();
    r.cameraTimer?.cancel();
    r.deadline?.cancel();
    // The host has not sent invitations when cancelling the initial prompt.
    if (!r.host || r.joined) _all(r, 'leave');
    r.speechExpiry?.cancel();
    _room = null;
    if (_core.mesh.isNative) {
      fire(_camera.stop());
      fire(r.player.close());
    }
    try {
      r.audio?.stop();
    } catch (_) {
      // Finish closing peer links even when the audio service has gone away.
    }
    for (final link in r.links.values) {
      link.close();
    }
    r.sent.clear();
    r.received.clear();
    r.frames.clear();
    final chat = _core.chatOf(r.group);
    if (record &&
        !_core._delivery.closed &&
        chat?.type == 'group' &&
        !chat!.vaultHidden &&
        !chat.excluded &&
        (!r.host || r.joined)) {
      final start = r.started;
      final outcome =
          reason ??
          (start != null
              ? 'ended'
              : r.host
              ? 'cancelled'
              : !r.joined
              ? 'declined'
              : 'cancelled');
      _core._logCall(
        r.group,
        outcome,
        start == null ? 0 : max(0, r.clock.elapsedMilliseconds - start),
        r.host ? 'out' : 'in',
        r.video,
        group: true,
        quality: start == null ? null : r.diagnostics.finish(outcome),
        route: r.mediaPaths.isEmpty ? null : r.mediaPaths.join(' · '),
        participants: [...r.members],
        clips: [...r.clips],
      );
    }
    notifyListeners();
  }

  void close() {
    _leave(record: false);
    _expiry?.cancel();
    archive = null;
  }
}
