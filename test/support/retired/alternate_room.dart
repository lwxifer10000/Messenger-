part of 'alternate_call.dart';

extension AlternateRooms on AlternateCall {
  static bool supported(RoomRoster roster) =>
      roster.names.containsKey(roster.self) &&
      roster.names.length >= 2 &&
      roster.names.length <= 4;

  Future<void> dialRoom(int id, RoomRoster roster, bool video) async {
    if (id >= 0 || !supported(roster)) throw StateError('room size');
    _begin(id, hex(random(16)), video, true);
    _room = _Room(this, roster, roster.self);
    await _send('ring');
  }

  void checkRoom(RoomRoster roster) {
    final room = _room;
    if (room != null &&
        (roster.self != room.roster.self || !room.matches(roster.names.keys))) {
      end(remote: true);
    } else {
      room?.refreshMembership();
    }
  }

  Future<void> inputRoom(int id, RoomRoster roster, RoomSignal event) async {
    final m = event.item, sender = event.member;
    if (_closed ||
        !permitted() ||
        id >= 0 ||
        m.mine ||
        !supported(roster) ||
        !roster.names.containsKey(sender) ||
        sender == roster.self ||
        !m.body.startsWith(roomPrefix) ||
        m.body.length > 12000 ||
        DateTime.now().difference(m.time).inSeconds.abs() > 60) {
      return;
    }
    Object? raw;
    try {
      raw = jsonDecode(m.body.substring(roomPrefix.length));
    } on FormatException {
      return;
    }
    if (raw is! Map) return;
    final token = raw['id'], kind = raw['k'], v = raw['v'], ts = raw['ts'];
    if (token is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(token) ||
        v is! bool ||
        ts is! int ||
        (DateTime.now().millisecondsSinceEpoch - ts).abs() > 60000) {
      return;
    }
    if (kind == 'ring') {
      if (active || _seen.contains(token)) return;
      final members = raw['members'];
      if (members is! List ||
          members.length != roster.names.length ||
          !members.toSet().containsAll(roster.names.keys)) {
        return;
      }
      incomingItem = m.id;
      _begin(id, token, v, false, sentAt: ts);
      _room = _Room(this, roster, sender);
      return;
    }
    final room = _room;
    if (room == null ||
        peer != id ||
        _id != token ||
        video != v ||
        !room.matches(roster.names.keys)) {
      return;
    }
    if (kind == 'end') {
      if (sender == room.host) {
        end(remote: true);
      } else {
        room.drop(sender);
      }
      return;
    }
    if (room.left.contains(sender)) return;
    if (raw['to'] == roster.self && raw.containsKey('epoch')) {
      await room.links[sender]?.input(raw);
      return;
    }
    if (kind == 'join') {
      room.joined.add(sender);
      await room.connect();
    } else if (raw['to'] == roster.self &&
        validRtcSdp(raw['sdp']) &&
        stage != SecondaryStage.incoming) {
      await room.sdp(sender, kind, raw['sdp']);
    }
  }
}

/// One authenticated SimpleX group thread for signalling, a dedicated DTLS
/// data channel per pair. Member IDs always come from SimpleX, never a payload.
class _Room {
  _Room(this.call, this.roster, this.host)
    : token = call._id,
      player = call.playout() {
    joined.add(host);
    refreshMembership();
  }
  Timer? membership;
  void refreshMembership() {
    membership?.cancel();
    membership = Timer(const Duration(seconds: 25), () {
      if (identical(call._room, this)) {
        call.failed = true;
        call.end(remote: true);
      }
    });
  }

  final AlternateCall call;
  final RoomRoster roster;
  final String host, token;
  final GroupPlayout player;
  final links = <String, _RecoveringLink>{};
  final joined = <String>{},
      up = <String>{},
      left = <String>{},
      answered = <String>{};
  final images = <String, Uint8List>{};
  final deadlines = <String, Timer>{};
  bool get current => call._current(token) && identical(this, call._room);
  bool matches(Iterable<String> ids) =>
      ids.length == roster.names.length &&
      roster.names.keys.toSet().containsAll(ids);
  bool offers(String remote) =>
      roster.self == host ||
      (remote != host && roster.self.compareTo(remote) < 0);

  Future<void> post(
    String kind, {
    String? to,
    String? description,
    int? epoch,
  }) async {
    if (!current) return;
    try {
      if (description != null && !validRtcSdp(description)) {
        throw const FormatException();
      }
      await call.signal(
        call.peer,
        roomPrefix +
            jsonEncode({
              'id': token,
              'k': kind,
              'v': call.video,
              'ts': DateTime.now().millisecondsSinceEpoch,
              if (kind == 'ring') 'members': roster.names.keys.toList(),
              'epoch': ?epoch,
              'to': ?to,
              'sdp': ?description,
            }),
      );
    } catch (e) {
      if (current && kind != 'end' && epoch == null) {
        call._fail(e);
      } else {
        diagLog('room signal ${e.runtimeType}');
      }
    }
  }

  Future<void> connect() async {
    if (!current || call.stage == SecondaryStage.incoming) return;
    for (final id in joined.toList()) {
      if (id != roster.self &&
          offers(id) &&
          !links.containsKey(id) &&
          !left.contains(id)) {
        await start(id, null);
      }
    }
  }

  Future<void> sdp(String id, Object? kind, String description) async {
    if (kind == 'offer' && !offers(id) && !links.containsKey(id)) {
      await start(id, description);
    } else if (kind == 'answer' &&
        offers(id) &&
        links.containsKey(id) &&
        answered.add(id)) {
      try {
        await links[id]!.answer(description);
      } catch (e) {
        if (current) drop(id);
      }
    }
  }

  Future<void> start(String id, String? offer) async {
    if (!current) return;
    try {
      final link = links[id] = _RecoveringLink(
        call,
        (kind, epoch, sdp) =>
            post(kind, to: id, epoch: epoch, description: sdp),
      );
      bool valid() => current && links[id] == link;
      deadlines[id] = Timer(const Duration(seconds: 30), () {
        if (valid()) drop(id);
      });
      final desc = await link
          .start(
            RtcOptions.turn('turns:relay.example.org:443', 'user', 'test'),
            offer,
            (bytes) {
              if (valid() &&
                  up.contains(id) &&
                  call.stage == SecondaryStage.live) {
                receive(id, bytes);
              }
            },
            (connected) {
              if (!valid()) return;
              if (!connected) {
                drop(id);
                return;
              }
              deadlines.remove(id)?.cancel();
              up.add(id);
              if (roster.self == host || up.contains(host)) {
                unawaited(call._openMic(token));
              }
              call.changed();
            },
          )
          .timeout(const Duration(seconds: 15));
      if (valid()) {
        await post(
          offer == null ? 'offer' : 'answer',
          to: id,
          description: desc,
        );
      }
    } catch (e) {
      diagLog('room connection ${e.runtimeType}');
      if (current) drop(id);
    }
  }

  void receive(String id, Uint8List bytes) {
    if (bytes.length < 2 || bytes.length > 61000) return;
    final data = Uint8List.sublistView(bytes, 1);
    if (bytes.first == 0) {
      final source = roster.names.keys.toList().indexOf(id);
      unawaited(
        player.play(source, data).catchError((Object e) {
          if (current) diagLog('room audio ${e.runtimeType}');
        }),
      );
    } else if (call.video && bytes.first == 1 && isVideoImage(data)) {
      images[id] = data;
      call.changed();
    } else if (bytes.first == 2) {
      images.remove(id);
      call.changed();
    }
  }

  void broadcast(Uint8List bytes) {
    for (final id in up.toList()) {
      final link = links[id];
      if (link == null || !current) continue;
      unawaited(
        link.send(bytes).catchError((Object e) {
          if (current) drop(id);
          return false;
        }),
      );
    }
  }

  void drop(String id) {
    if (!current) return;
    left.add(id);
    deadlines.remove(id)?.cancel();
    final link = links.remove(id);
    if (link != null) unawaited(call._release(link.close()));
    up.remove(id);
    images.remove(id);
    if (id == host ||
        left.length >= roster.names.length - 1 ||
        up.isEmpty && call.stage == SecondaryStage.live) {
      call.end(remote: id == host);
    } else {
      call.changed();
    }
  }

  void close() {
    membership?.cancel();
    for (final timer in deadlines.values) {
      timer.cancel();
    }
    for (final link in links.values) {
      unawaited(call._release(link.close()));
    }
    unawaited(call._release(player.close()));
  }
}
