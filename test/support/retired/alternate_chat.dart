import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'alternate_call.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ripplo/simplex/account.dart' show simplexSupported;
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'legacy_vault.dart';
import 'package:ripplo/core/diagnostic_log.dart';

/// No Messenger identifiers, address book, network selection or Signal store
/// are passed to this separate SimpleX account.
class AlternateChat {
  AlternateChat(this._book, this.allowed, {this.open = _native});
  Notebook _book;
  Notebook get book => _book;
  final bool Function() allowed;
  final Future<SimplexChat> Function(Notebook) open;
  static Future<SimplexChat> _native(Notebook book) async {
    if (!simplexSupported) throw StateError('unsupported');
    final key = await book.alternateAccount();
    final root = await getApplicationSupportDirectory();
    final dir = Directory('${root.path}/private-smp/${key.scope}');
    await dir.create(recursive: true);
    book.check();
    return SimplexChat(
      await NativeSimplex.open('${dir.path}/chat', key.password),
    );
  }

  // The FFI runtime caches a controller per path. Finish stopping the old
  // session before another PIN entry can reuse that controller.
  static Future<void> _tail = Future.value();
  static AlternateChat? _active;
  SimplexChat? _engine;
  SxPolicy? policy;
  bool _closed = false;
  ({int peer, String token})? _held;
  bool get holding => _held != null && running && allowed() && _active == this;
  static bool get holdingCall => _active?.holding == true;

  // Drop the notebook key and revoke normal messaging. Only control
  // messages bound to the previously accepted call can still pass.
  bool holdCall(AlternateCall call) {
    if (call.stage != SecondaryStage.live || _active != this || !running) {
      return false;
    }
    if (_held != null) {
      return holding && _held!.peer == call.peer && _held!.token == call.pipId;
    }
    if (!valid) return false;
    _held = (peer: call.peer, token: call.pipId);
    book.lock();
    return true;
  }

  bool _matches(int peer, String body) {
    final held = _held;
    final prefix = peer < 0 ? roomPrefix : AlternateCall.prefix;
    if (held == null ||
        held.peer != peer ||
        !holding ||
        body.length > 12000 ||
        !body.startsWith(prefix)) {
      return false;
    }
    try {
      final data = jsonDecode(body.substring(prefix.length));
      return data is Map &&
          data['id'] is String &&
          'secondary-${data['id']}' == held.token &&
          const {
            'join',
            'offer',
            'answer',
            'retry',
            'reoffer',
            'reanswer',
            'end',
          }.contains(data['k']);
    } on FormatException {
      return false;
    }
  }

  Future<int> sendControl(int peer, String body) => _queue(() async {
    if (!running || (!valid && !_matches(peer, body))) {
      throw StateError('inactive call');
    }
    return _engine!.send(peer, body);
  });

  Future<void> pollHeld(AlternateCall call, Map<int, int> cursor) async {
    final id = call.peer;
    bool same() =>
        holding &&
        call.active &&
        call.pipId == _held?.token &&
        id == _held?.peer;
    if (!same()) return;
    // Do not wait for a signalling reply inside the engine's serial queue.
    final events = await _queue(() async {
      if (!same()) throw StateError('inactive call');
      if (id < 0) {
        final members = await _engine!.roomRoster(id);
        return (members: members, items: await _engine!.roomSignals(id));
      }
      return (
        members: null as RoomRoster?,
        items: [
          for (final m in await _engine!.history(id)) (member: '', item: m),
        ],
      );
    });
    if (!same()) return;
    if (events.members case final roster?) call.checkRoom(roster);
    for (final e in events.items) {
      if (!same()) return;
      final m = e.item;
      if (m.id <= (cursor[id] ?? 0)) continue;
      if (!m.mine && _matches(id, m.body)) {
        if (id < 0) {
          await call.inputRoom(id, events.members!, e);
        } else {
          await call.input(id, m);
        }
      }
      cursor[id] = m.id;
    }
  }

  bool get running => _engine?.running == true && !_closed;
  String? get name => _engine?.name;
  bool get valid => !_closed && book.alternate && book.valid && allowed();
  void _check() {
    if (!valid) throw StateError('profile locked');
  }

  Future<T> _queue<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> prepare() => _queue(() async {
    _check();
    final previous = _active;
    if (previous != null && previous._closed) {
      await previous._stopNow();
      _check();
    }
    if (_active != null && _active != this) throw StateError('profile busy');
    _active = this;
    final engine = _engine ??= await open(book);
    _check();
    final rules = await engine.prepare();
    _check();
    policy = rules;
  });
  Future<void> connect(String alias) => _queue(() async {
    _check();
    final client = _engine!;
    if (client.name == null) await client.create(alias.trim());
    _check();
    await client.accept(policy!);
    _check();
    await client.start();
    if (!valid) {
      await client.stop();
      _check();
    }
  });
  Future<T> _use<T>(Future<T> Function(SimplexChat) task) => _queue(() async {
    _check();
    if (!running) throw StateError('offline');
    final result = await task(_engine!);
    _check();
    return result;
  });
  Future<List<SxContact>> contacts() => _use((c) => c.contacts());
  Future<List<SxContact>> groups() => _use((c) => c.alternateGroups());
  Future<String> createGroup(String name) => _use((c) async {
    final id = await c.createAlternateGroup(name);
    _check();
    return c.alternateGroupLink(id, create: true);
  });
  Future<String> groupLink(int id, {bool create = false}) =>
      _use((c) => c.alternateGroupLink(id, create: create));
  Future<void> joinGroup(String link) =>
      _use((c) => c.joinAlternateGroup(link));
  Future<String> invite() => _use((c) async => (await c.invite()).link);
  Future<int> join(String link) => _use((c) => c.join(link));
  Future<RoomRoster> roster(int id) => _use((c) => c.roomRoster(id));
  Future<List<RoomSignal>> signals(int id) => _use((c) => c.roomSignals(id));
  Future<List<SxText>> history(int id) => _use((c) => c.history(id));
  Future<int> send(int id, String body) => _use((c) => c.send(id, body));
  Timer? _handover;
  int _change = 0;
  static void networkChanged(String transport, bool online) {
    final current = _active;
    if (current == null || current._engine?.running != true) return;
    current._handover?.cancel();
    final change = ++current._change;
    bool valid() =>
        _active == current &&
        current._change == change &&
        !current._stopping &&
        (current.valid || current.holding || current._eligible);
    void schedule(int attempt) {
      current._handover = Timer(
        Duration(milliseconds: [350, 1500, 4500][attempt]),
        () async {
          try {
            await current._queue(() async {
              if (!valid()) return;
              final engine = current._engine!;
              await engine.network(transport, online: online);
              if (online && valid()) await engine.reconnect();
            });
            if (valid() && online) await current.checkAlerts();
          } catch (e) {
            diagLog('secondary network ${e.runtimeType}');
            if (valid() && attempt < 2) schedule(attempt + 1);
          }
        },
      );
    }

    schedule(0);
  }

  Map<int, int> get resumeCursors => {
    ..._seen,
    if (_ring case final ring?) ring.peer: ring.item - 1,
  };
  Timer? _background;
  bool _stopping = false;
  bool _checking = false;
  final _seen = <int, int>{};
  Future<bool> Function(String)? _alert;

  // The UI session is locked. Only the retained SimpleX controller reads
  // changed histories for call control. Notifications contain no peer IDs.
  bool _watchService = false;
  bool Function()? _allowCalls;
  ({int peer, int item, String id, String member, bool video, int expires})?
  _ring;
  final _handled = <String, int>{};
  int? get ringingPeer => _ring?.peer;
  int? get ringingItem => _ring?.item;

  // Return the same controller only after authentication of the same vault.
  static Future<AlternateChat?> resume(Notebook unlocked) async {
    final current = _active;
    if (current == null ||
        !unlocked.valid ||
        !unlocked.sameAlternate(current.book)) {
      return null;
    }
    return current._queue(() async {
      if (_active != current || !current._eligible || !unlocked.valid) {
        return null;
      }
      await current._alert!('silence');
      if (!unlocked.valid || !current._eligible) return null;
      current._background?.cancel();
      current._background = null;
      current._book = unlocked;
      current._closed = false;
      return current;
    });
  }

  Future<bool> _inspect(SxContact chat) async {
    final engine = _engine!, peer = chat.id;
    final after = _seen[peer] ?? 0;
    final messages = peer < 0
        ? await engine.roomSignals(peer)
        : [for (final m in await engine.history(peer)) (member: '', item: m)];
    final prefix = peer < 0 ? roomPrefix : AlternateCall.prefix;
    var ordinary = false;
    for (final e in messages) {
      final m = e.item;
      if (m.mine || m.id <= after) continue;
      if (!m.body.startsWith(prefix)) {
        ordinary = true;
        continue;
      }
      if (m.body.length > 12000) continue;
      Object? data;
      try {
        data = jsonDecode(m.body.substring(prefix.length));
      } on FormatException {
        continue;
      }
      if (data is! Map) continue;
      final id = data['id'], ts = data['ts'], video = data['v'];
      final now = DateTime.now().millisecondsSinceEpoch;
      if (id is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
          video is! bool ||
          ts is! int ||
          ts > now + 15000 ||
          ts + 60000 <= now ||
          (m.time.millisecondsSinceEpoch - now).abs() > 60000) {
        continue;
      }
      final old = _ring;
      if (data['k'] == 'end' &&
          old != null &&
          old.peer == peer &&
          old.id == id &&
          old.member == e.member &&
          old.video == video) {
        _ring = null;
      } else if (data['k'] == 'ring' &&
          old == null &&
          !_handled.containsKey(id)) {
        if (peer < 0) {
          final roster = await engine.roomRoster(peer);
          final members = data['members'];
          if (!AlternateRooms.supported(roster) ||
              e.member == roster.self ||
              !roster.names.containsKey(e.member) ||
              members is! List ||
              members.length != roster.names.length ||
              !members.toSet().containsAll(roster.names.keys)) {
            continue;
          }
        }
        _handled[id] = ts + 60000;
        _ring = (
          peer: peer,
          item: m.id,
          id: id,
          member: e.member,
          video: video,
          expires: ts + 60000,
        );
      }
    }
    return ordinary ||
        peer < 0 && !messages.any((s) => s.item.id == chat.latest);
  }

  void watchService(
    Future<bool> Function(String) alert, {
    bool Function()? allowCalls,
  }) {
    _allowCalls = allowCalls;
    _alert = alert;
    _watchService = true;
  }

  bool retain(
    List<SxContact> baseline,
    Future<bool> Function(String) alert, {
    ({int peer, int item})? incoming,
  }) {
    if (!running || (!valid && !holding) || _active != this) return false;
    _held = null;
    _alert = alert;
    if (incoming != null &&
        _ring?.item == incoming.item &&
        _ring?.peer == incoming.peer) {
      _handled.remove(_ring!.id);
    }
    _ring = null;
    for (final c in baseline) {
      _seen[c.id] = c.latest;
    }
    if (incoming != null) _seen[incoming.peer] = incoming.item - 1;
    _closed = true;
    if (incoming != null) scheduleMicrotask(() => unawaited(checkAlerts()));
    _background = Timer.periodic(
      Duration(seconds: _allowCalls == null ? 15 : 5),
      (_) => unawaited(checkAlerts()),
    );
    return true;
  }

  bool get _eligible => _background != null && !_stopping && allowed();
  Future<void> checkAlerts() async {
    if (_checking || _background == null) return;
    _checking = true;
    try {
      await _queue(() async {
        if (_active != this) return;
        if (!_eligible) {
          await _stopNow();
          return;
        }
        if (_watchService && !await _serviceRunning()) {
          await _stopNow();
          return;
        }
        final rows = [
          ...await _engine!.contacts(),
          ...await _engine!.alternateGroups(),
        ];
        if (!_eligible) {
          await _stopNow();
          return;
        }
        final old = _ring;
        final now = DateTime.now().millisecondsSinceEpoch;
        _handled.removeWhere((_, expiry) => expiry <= now);
        final calls = _allowCalls?.call() == true;
        if (!calls ||
            old != null &&
                (old.expires <= now || !rows.any((c) => c.id == old.peer))) {
          _ring = null;
        }
        var changed = false;
        for (final c in rows) {
          if (c.latest <= (_seen[c.id] ?? 0)) continue;
          if (!calls || await _inspect(c)) changed = changed || c.unread > 0;
        }
        if (!_eligible) return;
        final ring = _ring;
        if (old != ring) {
          if (old != null) await _alert!('silence');
          if (ring != null && _allowCalls?.call() == true) {
            final remaining =
                ring.expires - DateTime.now().millisecondsSinceEpoch;
            if (remaining > 0 &&
                !await _alert!('ring:${remaining.clamp(1, 60000)}')) {
              changed = true;
            }
          }
        }
        if (changed && !await _alert!('notify')) {
          await _stopNow();
          return;
        }
        for (final c in rows) {
          _seen[c.id] = c.latest;
        }
      });
    } catch (error) {
      diagLog('secondary monitor ${error.runtimeType}');
    } finally {
      _checking = false;
    }
  }

  Future<bool> _serviceRunning() async {
    try {
      return await _alert!('running');
    } catch (error) {
      diagLog('secondary service unavailable ${error.runtimeType}');
      return false;
    }
  }

  static Future<void> stopBackground() async {
    final current = _active;
    if (current?._background != null) await current!.close();
  }

  Future<void> _stopNow() async {
    if (_active != this) return;
    _handover?.cancel();
    _background?.cancel();
    _background = null;
    try {
      await _engine?.stop();
      _active = null;
    } finally {
      _stopping = true;
      if (_alert != null) await _alert!('clear');
      _ring = null;
      _handled.clear();
      _seen.clear();
    }
  }

  Future<void> close() {
    _closed = true;
    _stopping = true;
    return _queue(_stopNow);
  }
}
