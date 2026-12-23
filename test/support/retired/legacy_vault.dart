// Pre-removal format fixture. Used only for upgrade and isolation tests.
import 'dart:async';

import 'package:ripplo/crypto/contact_card_codec.dart' show RipploError;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/util/byte_encoding.dart';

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

typedef VaultFile = ({String id, String name, int size});

class Notebook {
  Notebook._(this._owner, this._epoch, this._key);
  final PrivateVault _owner;
  final int _epoch;
  final Uint8List? _key;
  bool get alternate => _key != null;
  bool sameAlternate(Notebook other) =>
      alternate && other.alternate && identical(_owner, other._owner);
  bool get valid => !_owner.closed && _epoch == _owner._epoch;
  void check() {
    if (!valid) throw StateError('vault locked');
  }

  void lock() {
    if (valid) _owner.lock();
    _key?.fillRange(0, _key.length, 0);
  }

  // Independent random database password, wrapped by the PIN notebook.
  Future<({String scope, String password})> alternateAccount() =>
      _owner.serial(() async {
        check();
        if (!alternate) throw StateError('wrong profile');
        const slot = '${_root}account';
        final stored = await _owner.db.getBin('kv', slot);
        check();
        final cipher = Vault(_key!);
        final data = stored == null
            ? random(48)
            : await cipher.open(stored, utf8(slot));
        try {
          check();
          if (data.length != 48) throw const FormatException();
          if (stored == null) {
            final sealed = await cipher.seal(data, utf8(slot));
            check();
            await _owner.db.putBin('kv', slot, sealed);
          }
          check();
          return (
            scope: hex(data.sublist(0, 16)),
            password: hex(data.sublist(16)),
          );
        } finally {
          data.fillRange(0, data.length, 0);
        }
      });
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
