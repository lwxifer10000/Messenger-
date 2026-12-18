import 'app_database.dart';

typedef ReferenceKey = ({String profile, String peer, int addedAt});
typedef SignalReference = ({int dbm, bool automatic});

/// Contains only the model's one-metre power, never individual samples,
/// Bluetooth addresses, RTT distances or a history of nearby devices.
/// Db seals values and Android protects row names with PrivateIndex.
class BluetoothReferences {
  BluetoothReferences(this._db);
  final Db _db;
  Future<void> _tail = Future.value();

  // Serialize deletion with writes that may still be encrypting in the
  // background. A failed operation must not block a later reset.
  Future<T> _ordered<T>(Future<T> Function() action) {
    final work = _tail.then((_) => action());
    _tail = work.then<void>((_) {}, onError: (Object _) {});
    return work;
  }

  Future<SignalReference?> load(ReferenceKey key) => _ordered(() async {
    final value = await _db.get('kv', 'btReference/${key.peer}');
    if (value
        case {
          'v': 1,
          'profile': String profile,
          'contact': int added,
          'dbm': int dbm,
          'automatic': bool automatic,
        }
        when profile == key.profile &&
            added == key.addedAt &&
            dbm >= -90 &&
            dbm <= -25) {
      return (dbm: dbm, automatic: automatic);
    }
    return null;
  });

  Future<void> save(ReferenceKey key, SignalReference reference) =>
      _ordered(() async {
        if (reference.dbm < -90 ||
            reference.dbm > -25 ||
            key.profile.isEmpty ||
            key.peer.isEmpty) {
          throw ArgumentError('Invalid Bluetooth reference');
        }
        await _db.put('kv', 'btReference/${key.peer}', {
          'v': 1,
          'profile': key.profile,
          'contact': key.addedAt,
          'dbm': reference.dbm,
          'automatic': reference.automatic,
        });
      });

  Future<void> forget(String peer) =>
      _ordered(() => _db.del('kv', 'btReference/$peer'));
}
