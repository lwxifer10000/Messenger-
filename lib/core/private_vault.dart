import 'dart:async';
import 'diagnostic_log.dart';
import '../crypto/contact_card_codec.dart' show RipploError;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import '../crypto/database_vault.dart';
import '../data/app_database.dart';
import '../util/byte_encoding.dart';

const _root = 'ultraVault/';
const _notes = '${_root}notes';
const _alternate = '${_root}alternate';

/// Db encrypts every record with the device vault. The alternate notebook
/// additionally requires its PIN, even after the underlying Db is unlocked.
class PrivateVault {
  PrivateVault(this.db);
  final Db db;
  Future<void> _tail = Future.value();
  bool closed = false;
  int _epoch = 0;
  bool _checking = false;
  Future<bool> get configured => db.has('kv', _alternate);
  static Future<Uint8List> _derive(String pin, Uint8List salt) =>
      Isolate.run(() async {
        final kdf = Argon2id(
          parallelism: 1,
          memory: 19456,
          iterations: 2,
          hashLength: 32,
        );
        final key = await kdf.deriveKey(
          secretKey: SecretKey(utf8(pin)),
          nonce: salt,
        );
        return Uint8List.fromList(await key.extractBytes());
      });
  static bool validPin(String pin) => RegExp(r'^[0-9]{8,16}$').hasMatch(pin);
  Future<void> configure(Notebook session, String pin) => serial(() async {
    session.check();
    if (session.alternate ||
        !identical(session._owner, this) ||
        !validPin(pin) ||
        await configured) {
      throw StateError('invalid setup');
    }
    final salt = random(16), key = await _derive(pin, salt);
    try {
      final data = await Vault(key).seal(utf8('[]'), utf8(_alternate));
      session.check();
      await db.put('kv', _alternate, {'salt': b64(salt), 'data': b64(data)});
    } finally {
      key.fillRange(0, key.length, 0);
    }
  });
  Future<Notebook?> enter(String pin) async {
    if (!validPin(pin) || _checking || closed) return null;
    _checking = true;
    final epoch = _epoch;
    try {
      final row = await db.get('kv', _alternate) as Map?;
      if (row == null) return null;
      const attempts = '${_root}attempts';
      final limits = await db.get('kv', attempts) as Map?;
      final time = DateTime.now().millisecondsSinceEpoch;
      if ((limits?['next'] as int? ?? 0) > time) return null;
      final failures = ((limits?['n'] as int? ?? 0) + 1).clamp(1, 9);
      await db.put('kv', attempts, {
        'n': failures,
        'next': time + (1000 << (failures - 1)),
      });
      final key = await _derive(pin, unb64(row['salt'] as String));
      var kept = false;
      try {
        await Vault(key).open(unb64(row['data'] as String), utf8(_alternate));
        await db.del('kv', attempts);
        if (closed || epoch != _epoch) return null;
        kept = true;
        return Notebook._(this, epoch, key);
      } on RipploError {
        return null;
      } finally {
        if (!kept) key.fillRange(0, key.length, 0);
      }
    } finally {
      _checking = false;
    }
  }

  Future<T> serial<T>(Future<T> Function() work) {
    final result = _tail.then((_) {
      if (closed) throw StateError('vault closed');
      return work();
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Notebook?> open(Future<bool> Function() authenticate) async {
    final epoch = _epoch;
    if (closed || !await authenticate() || closed || epoch != _epoch) {
      return null;
    }
    return Notebook._(this, epoch, null);
  }

  void lock() => _epoch++;
  void close() {
    closed = true;
    lock();
  }
}

class Notebook {
  Notebook._(this._owner, this._epoch, this._key);
  final PrivateVault _owner;
  final int _epoch;
  final Uint8List? _key;
  bool get alternate => _key != null;
  bool get valid => !_owner.closed && _epoch == _owner._epoch;
  void check() {
    if (!valid) throw StateError('vault locked');
  }

  void lock() {
    if (valid) _owner.lock();
    _key?.fillRange(0, _key.length, 0);
  }

  Future<List<String>> notes() => _owner.serial(_read);
  Future<List<String>> _read() async {
    check();
    final db = _owner.db;
    final row = await db.get('kv', alternate ? _alternate : _notes);
    check();
    if (!alternate) return List<String>.from((row as List?) ?? const []);
    final data = await Vault(
      _key!,
    ).open(unb64((row as Map)['data'] as String), utf8(_alternate));
    check();
    return List<String>.from(jsonDecode(unutf8(data)) as List);
  }

  Future<void> add(String text) => _owner.serial(() async {
    if (text.trim().isEmpty || text.length > 4096) {
      throw const FormatException();
    }
    final entries = await _read();
    if (entries.length >= 250) throw StateError('full');
    entries.add(text);
    await _write(entries);
  });
  Future<void> remove(int index, String expected) => _owner.serial(() async {
    final entries = await _read();
    if (entries[index] != expected) throw StateError('changed');
    entries.removeAt(index);
    await _write(entries);
  });
  Future<void> _write(List<String> notes) async {
    check();
    final db = _owner.db;
    if (utf8(jsonEncode(notes)).length > 512 * 1024) throw StateError('full');
    if (!alternate) return db.put('kv', _notes, notes);
    final row = await db.get('kv', _alternate) as Map;
    final data = await Vault(
      _key!,
    ).seal(utf8(jsonEncode(notes)), utf8(_alternate));
    check();
    await db.put('kv', _alternate, {...row, 'data': b64(data)});
  }
}

typedef PrivatePost =
    Future<void> Function(
      String peer,
      Map<String, Object?> packet,
      bool Function() current,
    );

/// Private text uses the same Signal identity as the paired contact. There
/// are deliberately no rows in chats, messages, drafts, or the shared outbox.
class PrivateRooms {
  PrivateRooms(this.vault, this.post, {int Function()? clock})
    : now = clock ?? _now;
  static int _now() => DateTime.now().millisecondsSinceEpoch;
  final int Function() now;
  final PrivateVault vault;
  final PrivatePost post;
  static const _prefix = '${_root}room/';
  static final _id = RegExp(r'^[a-f0-9]{32}$');
  static const durations = [0, 900000, 3600000, 28800000, 86400000];
  int revision = 0;
  bool _closed = false;
  bool get live => !vault.closed && !_closed;
  Timer? _timer;
  int? _next;
  void close() {
    _closed = true;
    _timer?.cancel();
  }

  void _schedule(int end) {
    if (!live || end == 0 || (_next != null && _next! <= end)) return;
    _timer?.cancel();
    _next = end;
    _timer = Timer(
      Duration(milliseconds: (end - now()).clamp(1, 86460000)),
      () {
        _next = null;
        unawaited(sweep());
      },
    );
  }

  Future<void> sweep() async {
    if (!live) return;
    try {
      await vault.serial(() async {
        for (final key in await _keys()) {
          if (!live) return;
          final row = await vault.db.get('kv', key) as Map?;
          final end = row?['end'] as int? ?? 0;
          if (end == 0) continue;
          if (end <= now()) {
            await vault.db.del('kv', key);
            revision++;
          } else {
            _schedule(end);
          }
        }
      });
    } catch (error) {
      if (live) {
        diagLog('private expiry retry ${error.runtimeType}');
        _schedule(now() + 30000);
      }
    }
  }

  void _auth(Notebook session) {
    session.check();
    if (!live || session.alternate || !identical(session._owner, vault)) {
      throw StateError('locked');
    }
  }

  Future<List<String>> _keys() => vault.db.keysByPrefix('kv', '${_root}room');
  Future<Map<String, dynamic>?> _get(String id, {bool summary = false}) async {
    if (!_id.hasMatch(id)) throw const FormatException();
    final row = await vault.db.get('kv', '$_prefix$id') as Map?;
    if (row == null) return null;
    final value = Map<String, dynamic>.from(row);
    final end = value['end'] as int;
    if (end != 0 && end <= now()) {
      await vault.db.del('kv', '$_prefix$id');
      revision++;
      return null;
    }
    if (summary) return {'id': id, 'peer': value['peer'], 'end': end};
    if (end != 0) {
      final key = unb64(value['key'] as String);
      try {
        value['messages'] = jsonDecode(
          unutf8(
            await Vault(
              key,
            ).open(unb64(value.remove('sealed') as String), utf8('$id/$end')),
          ),
        );
      } finally {
        key.fillRange(0, key.length, 0);
      }
    }
    return value;
  }

  Future<void> _save(Map<String, dynamic> row) async {
    if (!live) throw StateError('closed');
    if (utf8(jsonEncode(row['messages'])).length > 512 * 1024) {
      throw StateError('full');
    }
    final stored = {...row};
    final end = row['end'] as int;
    if (end != 0) {
      if (end <= now()) throw StateError('expired');
      final key = row['key'] == null ? random(32) : unb64(row['key'] as String);
      try {
        stored['key'] = b64(key);
        stored['sealed'] = b64(
          await Vault(key).seal(
            utf8(jsonEncode(stored.remove('messages'))),
            utf8('${row['id']}/$end'),
          ),
        );
      } finally {
        key.fillRange(0, key.length, 0);
      }
    }
    if (!live || (end != 0 && end <= now())) throw StateError('expired');
    await vault.db.put('kv', '$_prefix${row['id']}', stored);
    _schedule(end);
    revision++;
  }

  Future<String> create(Notebook session, String peer, {int duration = 0}) =>
      vault.serial(() async {
        _auth(session);
        if (peer.isEmpty || !durations.contains(duration)) {
          throw const FormatException();
        }
        if ((await _keys()).length >= 64) throw StateError('full');
        _auth(session);
        final id = hex(random(16));
        final end = duration == 0 ? 0 : now() + duration;
        await _save({'id': id, 'peer': peer, 'end': end, 'messages': []});
        return id;
      });
  Future<List<Map<String, dynamic>>> list(
    Notebook session, {
    String? selected,
  }) => vault.serial(() async {
    _auth(session);
    final rows = <Map<String, dynamic>>[];
    for (final key in await _keys()) {
      _auth(session);
      final id = key.substring(_prefix.length);
      final row = await _get(id, summary: selected != null && selected != id);
      if (row != null) {
        row.remove('key');
        rows.add(row);
      }
    }
    _auth(session);
    return rows;
  });
  Future<void> send(Notebook session, String id, String text) async {
    final mid = hex(random(16));
    await vault.serial(() async {
      _auth(session);
      final row = await _get(id);
      _auth(session);
      if (row == null || text.trim().isEmpty || text.length > 2000) {
        throw const FormatException();
      }
      final messages = row['messages'] as List;
      if (messages.length >= 250) throw StateError('full');
      messages.add({'id': mid, 'mine': true, 'text': text, 'saved': false});
      await _save(row);
    });
    // The local commit succeeded. Surface a retry on the existing message
    // even if the relay disappeared, instead of creating another message.
    try {
      await retry(session, id, mid);
    } catch (error) {
      diagLog('private pending delivery ${error.runtimeType}');
    }
  }

  Future<void> retry(Notebook session, String id, String mid) async {
    _auth(session);
    final row = await vault.serial(() => _get(id));
    _auth(session);
    if (row == null) return;
    final m = (row['messages'] as List).firstWhere((e) => e['id'] == mid);
    if (m['mine'] != true || m['saved'] == true) return;
    final end = row['end'] as int;
    bool valid() => session.valid && live && (end == 0 || end > now());
    if (valid()) {
      await post(row['peer'] as String, {
        't': 'vaultText1',
        'room': id,
        'mid': mid,
        'end': end,
        'text': m['text'],
      }, valid);
    }
  }

  /// Called only after Signal decryption, identity matching and consent.
  Future<bool> accept(String peer, Map body, bool Function() current) async {
    final id = body['room'],
        mid = body['mid'],
        end = body['end'],
        text = body['text'];
    final ack = body['t'] == 'vaultSaved1';
    if (!live ||
        !current() ||
        peer.isEmpty ||
        id is! String ||
        mid is! String ||
        !_id.hasMatch(id) ||
        !_id.hasMatch(mid) ||
        end is! int ||
        (end != 0 && (end <= now() || end > now() + durations.last + 60000)) ||
        (!ack &&
            (body['t'] != 'vaultText1' ||
                text is! String ||
                text.trim().isEmpty ||
                text.length > 2000))) {
      return false;
    }
    bool valid() => live && current() && (end == 0 || end > now());
    final accepted = await vault.serial(() async {
      var row = await _get(id);
      if (row == null) {
        if (ack || (await _keys()).length >= 64) return false;
        row = {'id': id, 'peer': peer, 'end': end, 'messages': []};
      }
      if (!valid() || row['peer'] != peer || row['end'] != end) return false;
      final messages = row['messages'] as List;
      final old = messages.where((m) => m['id'] == mid).firstOrNull;
      if (ack) {
        if (old == null || old['mine'] != true) return false;
        old['saved'] = true;
      } else {
        if (old != null) return old['mine'] == false && old['text'] == text;
        if (messages.length >= 250) return false;
        messages.add({'id': mid, 'mine': false, 'text': text});
      }
      await _save(row);
      return true;
    });
    if (accepted && !ack && valid()) {
      await post(peer, {
        't': 'vaultSaved1',
        'room': id,
        'mid': mid,
        'end': end,
      }, valid);
    }
    return accepted;
  }
}
