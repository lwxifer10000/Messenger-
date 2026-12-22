import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../simplex/account.dart' show simplexSupported;
import '../simplex/chat.dart';
import '../simplex/native.dart';
import 'private_vault.dart';
import 'diagnostic_log.dart';

/// No Messenger identifiers, address book, network selection or Signal store
/// are passed to this foreground-only SimpleX account.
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
  Future<String> invite() => _use((c) async => (await c.invite()).link);
  Future<int> join(String link) => _use((c) => c.join(link));
  Future<List<SxText>> history(int id) => _use((c) => c.history(id));
  Future<int> send(int id, String body) => _use((c) => c.send(id, body));
  Future<void> close() {
    _closed = true;
    return _queue(() async {
      if (_active != this) return;
      try {
        await _engine?.stop();
        _active = null;
      } catch (error) {
        diagLog('alternate stop failed ${error.runtimeType}');
        rethrow;
      }
    });
  }
}
