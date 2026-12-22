import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../simplex/account.dart' show simplexSupported;
import '../simplex/chat.dart';
import '../simplex/native.dart';
import 'private_vault.dart';
import 'diagnostic_log.dart';

/// No Messenger identifiers, address book, network selection or Signal store
/// are passed to this separate SimpleX account.
class AlternateChat {
  AlternateChat(this.book, this.allowed, {this.open = _native});
  final Notebook book;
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
  Timer? _background;
  bool _stopping = false;
  bool _checking = false;
  final _seen = <int, int>{};
  Future<bool> Function(String)? _alert;

  // The PIN session is revoked before a background check can run. Only
  // counters are inspected. No notification contains a peer or a chat ID.
  bool _watchService = false;
  void watchService(Future<bool> Function(String) alert) {
    _alert = alert;
    _watchService = true;
  }

  bool retain(List<SxContact> baseline, Future<bool> Function(String) alert) {
    if (!running || !valid || _active != this) return false;
    _alert = alert;
    for (final c in baseline) {
      _seen[c.id] = c.latest;
    }
    _closed = true;

    _background = Timer.periodic(
      const Duration(seconds: 15),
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
        final changed = rows.any(
          (c) => c.unread > 0 && c.latest > (_seen[c.id] ?? 0),
        );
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
    _background?.cancel();
    _background = null;
    try {
      await _engine?.stop();
      _active = null;
    } finally {
      _stopping = true;
      if (_alert != null) await _alert!('clear');
      _seen.clear();
    }
  }

  Future<void> close() {
    _closed = true;
    _stopping = true;
    return _queue(_stopNow);
  }
}
