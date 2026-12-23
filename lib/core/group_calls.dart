part of 'messenger_core.dart';

const _groupTag = 7;

class _Room {
  _Room(this.group, this.id, this.members, this.video, this.self, this.online)
    : peers = members.where((id) => id != self).toSet();
  final String group, id, self;
  final List<String> members;
  final Set<String> peers;
  final bool video, online;
  final links = <String, _GroupLink>{};
  final configs = <String, RtcOptions?>{};
  int? addedAt;
  final invitedAt = now();
  int invitationBudget = 40000;
  bool ready(String p) =>
      received.containsKey(p) && (!online || links[p]?.open == true);
  bool get complete => peers.every(ready);
  void drop(String p) {
    links.remove(p)?.close();
    peers.remove(p);
    frames.remove(p);
    received.remove(p);
    sent.remove(p);
  }

  final identities = <String, String?>{};
  bool announced = false;
  final sent = <String, Uint8List>{};
  final received = <String, Uint8List>{};
  final last = <String, int>{}, seq = <String, int>{};
  final frames = <String, Uint8List>{};
  final player = GroupPlayout();
  final clock = Stopwatch()..start();
  final votes = <String>{}, finished = <String>{};
  final pending = <int>{};
  Timer? invitationTimer;
  Timer? timer, deadline, cameraTimer;
  CallAudio? audio;
  String? candidate, proposal, extensionId;
  final approvals = <String>{};
  Timer? proposalTimer;
  String? request;
  RecordingWriter? writer;
  bool joined = false,
      joining = false,
      muted = false,
      front = true,
      opening = false,
      shooting = false,
      starting = false;
  int serial = 0, keep = 7;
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
  bool get canRequest =>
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
                      isCallWifi(_core.neighborOf(peer, null)?.medium)));
  }

  bool _valid(_Room r) =>
      identical(r, _room) &&
      r.peers.every(
        (p) =>
            eligible(r.group, p, online: r.online, ongoing: true) &&
            (!r.online || identical(_core.rtc.options(p), r.configs[p])) &&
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
    if (!eligible(r.group, peer, online: r.online) ||
        _core.contactOf(peer)?.ik != r.identities[peer]) {
      return;
    }
    final c = _core.contactOf(peer)!;
    try {
      final body = {
        't': r.online ? 'gcNet1' : 'gc1',
        'a': action,
        'g': r.group,
        'id': r.id,
        'ts': action == 'invite' ? r.invitedAt + (r.addedAt ?? 0) : now(),
        'members': [...r.members],
        'video': r.video,
        ...data,
      };
      if (r.online) {
        await _core.mobile._post(
          peer,
          body,
          needed: () =>
              identical(_core.contactOf(peer), c) &&
              identical(_core.rtc.options(peer), r.configs[peer]) &&
              (const {'leave', 'no', 'stop', 'remove'}.contains(action) ||
                  (_valid(r) && r.peers.contains(peer))),
        );
        return;
      }
      final sealed = await _core._sealFor(c, utf8(jsonEncode(body)));
      if (!identical(_core.contactOf(peer), c) ||
          !eligible(r.group, peer) ||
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
    fire(_send(r, peer, 'join', {'key': b64(key), if (retry) 'retry': true}));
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
        const {'off', 'mentions'}.contains(chat['alerts'])) {
      return;
    }
    final left = r.invitationBudget - r.clock.elapsedMilliseconds;
    if (left > 0 && _valid(r)) _notice(left);
  }

  bool _expired(_Room r) {
    if (!identical(_room, r)) return true;
    if (r.live || r.clock.elapsedMilliseconds < r.invitationBudget) {
      return false;
    }
    leave();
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
        leave();
        _report('gcDisconnected');
        return;
      }
      if (r.live) {
        final ms = r.clock.elapsedMilliseconds;
        final expired = r.peers
            .where(
              (p) =>
                  (r.addedAt == null ||
                      p != r.members.last ||
                      ms - r.addedAt! > 45000) &&
                  ms - (r.last[p] ?? 0) > (r.online ? 65000 : 12000),
            )
            .toList();
        if (expired.isNotEmpty) {
          stopRecording();
          _clearProposal(r);
          for (final p in expired) {
            if (r.host) _all(r, 'remove', {'peer': p});
            r.drop(p);
          }
          if (r.peers.isEmpty) {
            leave();
            _report('gcDisconnected');
            return;
          }
          _changed(r);
        }
      }
      if (!r.joined) return;
      if (r.online) {
        for (final peer in r.peers.toList()) {
          if (r.received.containsKey(peer)) _checkLink(r, peer);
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
        if (r.host && r.announced) {
          // Heartbeats confirm the current recording epoch if a control was lost.
          _broadcast(r, 2, Uint8List.fromList([1]));
          return;
        }
        _broadcast(r, 2, Uint8List(0));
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
      await (_core.audio.ensureMic ?? _core._ensureMic)();
      if (_expired(r)) return;
      if (!_valid(r)) throw StateError('route');
      final mic = await _core.audio.create();
      if (_expired(r) || !_valid(r)) {
        mic.stop();
        return;
      }
      r.audio = mic;
      if (mic is OpusCallAudio) {
        mic.onSystemEnd = () {
          if (_room == r) leave();
        };
      }
      await mic.start((frames) {
        if (!r.muted && r.live && _valid(r)) {
          _broadcast(r, 0, packFrames(frames));
        }
      });
      if (_expired(r) || !_valid(r)) {
        mic.stop();
        if (_room == r) leave();
        return;
      }
      r.joined = true;
      if (r.host) _all(r, 'invite');
      for (final p in r.peers) {
        _joinKey(r, p);
      }
      _changed(r);
    } catch (e) {
      if (_room == r) {
        leave();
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
    if (r == null || r.id != id || r.group != group || r.online != online) {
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
    if (r.online != online) return;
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
      if (!eligible(r.group, extra, online: online)) {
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
        leave();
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
      } catch (_) {
        return;
      }
      _joinKey(r, from);
      if (online) _checkLink(r, from);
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
    if (r == null ||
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
    if (!_valid(r) || !r.live || !r.pending.add(kind)) return;
    final id = unhex(r.id);
    final seq = r.serial++;
    final token = approved && (r.announced || kind == 2)
        ? unhex(r.request!)
        : Uint8List(16);
    final plain = concat([
      Uint8List.fromList([kind]),
      token,
      data,
    ]);
    _save(r, r.self, kind, data);
    fire(
      Future.wait([
        for (final p in r.peers.where(r.ready)) _frame(r, p, id, seq, plain),
      ]).whenComplete(() => r.pending.remove(kind)),
    );
  }

  Future<void> _frame(
    _Room r,
    String peer,
    Uint8List id,
    int seq,
    Uint8List data,
  ) async {
    try {
      final bytes = await sealFrame(
        importCallKey(r.sent[peer]!),
        id,
        0,
        seq,
        data,
      );
      if (!_valid(r) || !r.peers.contains(peer)) return;
      if (r.online) {
        final link = r.links[peer];
        if (link != null && link.open) {
          await link.rtc!
              .send(
                concat([
                  Uint8List.fromList([_groupTag]),
                  bytes,
                ]),
              )
              .timeout(const Duration(seconds: 2));
        }
        return;
      }
      final hop = _core.neighborOf(peer, null);
      if (hop == null || !isCallWifi(hop.medium)) return;
      await _core.mesh
          .sendApp(
            hop.node,
            concat([
              Uint8List.fromList([_groupTag]),
              bytes,
            ]),
          )
          .timeout(const Duration(seconds: 2));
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
        r.online != online ||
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
            return hop != null && isCallWifi(hop.medium) && hop.node == from;
          }).firstOrNull;
    if (peer == null) return;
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
      final kind = frame.plain[0], key = '$peer/$kind';
      if (kind > 3 || frame.seq <= (r.seq[key] ?? -1)) return;
      r.seq[key] = frame.seq;
      r.last[peer] = r.clock.elapsedMilliseconds;
      final data = Uint8List.sublistView(frame.plain, 17);
      final vote = hex(Uint8List.sublistView(frame.plain, 1, 17));
      if (kind == 2) {
        if (r.request != null &&
            vote == r.request &&
            approved &&
            peer == r.members.first &&
            !r.announced &&
            data.length == 1 &&
            data.first == 1) {
          r.announced = true;
          notifyListeners();
        }
        if (r.announced &&
            vote != r.request &&
            (r.host || peer == r.members.first)) {
          stopRecording();
        }
        return;
      }
      if (kind == 3) {
        r.frames.remove(peer);
        notifyListeners();
        return;
      }
      if (kind == 1) {
        if (!r.video || !isVideoImage(data)) return;
        r.frames[peer] = data;
        notifyListeners();
      } else {
        final frames = unpackFrames(data);
        if (_core.mesh.isNative) {
          await r.player.play(r.members.indexOf(peer), data);
        } else {
          r.audio!.play(frames);
        }
      }
      if (vote == r.request) _save(r, peer, kind, data);
    } catch (e) {
      diagLog('group frame rejected ${e.runtimeType}');
    }
  }

  void addParticipant(String id) {
    final r = _room;
    if (r == null ||
        !canAdd ||
        r.members.contains(id) ||
        !eligible(r.group, id, online: r.online) ||
        !_valid(r)) {
      return;
    }
    _propose(r, id, hex(random(16)));
    _all(r, 'propose', {'peer': id, 'proposal': r.proposal});
  }

  void answerAddition(bool yes) {
    final r = _room;
    if (r == null || r.proposal == null) return;
    final data = {'peer': r.candidate, 'proposal': r.proposal};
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

  void mute() {
    final r = _room;
    if (r == null) return;
    r.muted = !r.muted;
    r.audio?.setMuted(r.muted);
    notifyListeners();
  }

  Future<void> camera({bool flip = false}) async {
    final r = _room;
    if (r == null || !r.live || !r.video || r.opening) return;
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
      if (!_valid(r)) return;
      if (!await _camera.start(r.front)) throw StateError('camera');
      if (!_valid(r)) {
        await _camera.stop();
        return;
      }
      r.cameraTimer = Timer.periodic(const Duration(milliseconds: 160), (
        timer,
      ) async {
        if (r.shooting || !_valid(r)) return;
        r.shooting = true;
        try {
          final image = await _camera.next();
          if (timer.isActive &&
              image != null &&
              isVideoImage(image) &&
              _valid(r)) {
            r.frames[r.self] = image;
            _broadcast(r, 1, image);
            notifyListeners();
          }
        } catch (e) {
          timer.cancel();
          r.cameraTimer = null;
          await _camera.stop();
          _report('gcCameraError');
        } finally {
          r.shooting = false;
        }
      });
      notifyListeners();
    } catch (e) {
      _report('gcCameraError');
    } finally {
      r.opening = false;
    }
  }

  void leave() {
    final r = _room;
    if (r == null) return;
    stopRecording();
    if (!r.host) _notice(0);
    _old.add(r.id);
    if (_old.length > 128) _old.remove(_old.first);
    _clearProposal(r);
    r.invitationTimer?.cancel();
    r.timer?.cancel();
    r.cameraTimer?.cancel();
    r.deadline?.cancel();
    _all(r, 'leave');
    _room = null;
    if (_core.mesh.isNative) {
      fire(_camera.stop());
      fire(r.player.close());
    }
    r.audio?.stop();
    for (final link in r.links.values) {
      link.close();
    }
    r.sent.clear();
    r.received.clear();
    r.frames.clear();
    notifyListeners();
  }

  void close() {
    leave();
    _expiry?.cancel();
    archive = null;
  }
}
