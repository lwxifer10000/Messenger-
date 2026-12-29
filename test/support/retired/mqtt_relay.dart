import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/util/byte_encoding.dart';
import 'package:ripplo/routing/delivery_adapter.dart';

typedef RelayDial = Future<WebSocket> Function(String url);

// In-memory fixture slots. No production endpoints or network dialer.
const relayServers = ['fixture-emqx.invalid', 'fixture-hivemq.invalid'];

// MQTT 3.1.1 clean sessions, QoS 0, no retention. The encrypted outbox,
// not a broker PUBACK, is responsible for retries and storage receipts.
Uint8List _packet(int header, List<int> body) {
  final bytes = [header];
  var n = body.length;
  do {
    final digit = n % 128;
    n ~/= 128;
    bytes.add(digit | (n == 0 ? 0 : 128));
  } while (n > 0);
  return concat([bytes, body]);
}

List<int> _string(String value) => [
  value.length >> 8,
  value.length & 255,
  ...value.codeUnits,
];

/// A WebSocket message may contain several MQTT packets or part of one.
Stream<(int, Uint8List)> mqttPackets(Stream<dynamic> stream) async* {
  int? header;
  var length = 0, shift = 0, offset = 0;
  Uint8List? body;
  await for (final data in stream) {
    if (data is! List<int> || data.length > 512 * 1024) {
      throw const FormatException();
    }
    var i = 0;
    while (i < data.length) {
      if (header == null) {
        header = data[i++];
        continue;
      }
      if (body == null) {
        final digit = data[i++];
        length |= (digit & 127) << shift;
        shift += 7;
        if (length > 136 * 1024 || shift > 21) throw const FormatException();
        if (digit >= 128) continue;
        body = Uint8List(length);
      }
      final count = min(length - offset, data.length - i);
      body.setRange(offset, offset + count, data, i);
      i += count;
      offset += count;
      if (offset == length) {
        yield (header, body);
        header = null;
        body = null;
        shift = length = offset = 0;
      }
    }
  }
}

class FixtureAdapter implements DeliveryAdapter {
  FixtureAdapter(this.dial);
  final RelayDial dial;
  @override
  int get slots => relayServers.length;
  @override
  RelayBus create(int index, List<RelayContact> contacts, void Function(RelayPeer) changed) =>
      _FixtureBus(relayServers[index], dial, contacts, changed);
}

// One multiplexed socket per provider. No names, address book IDs, phone
// numbers, invitations or raw Signal identities appear in broker topics.
class _FixtureBus implements RelayBus {
  _FixtureBus(this.url, this.dial, this.contacts, this.changed);
  final String url;
  final RelayDial dial;
  @override
  final List<RelayContact> contacts;
  final void Function(_FixturePeer) changed;
  @override
  final Map<String, _FixturePeer> peers = <String, _FixturePeer>{};
  WebSocket? _socket;
  Timer? _retry;
  Timer? _watch;
  int _failures = 0;
  bool _closed = false;
  bool get active => !_closed && contacts.any((p) => p.allowed());

  @override
  void close() {
    _closed = true;
    _retry?.cancel();
    _reset();
  }

  void _reset() {
    _watch?.cancel();
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(socket.close().catchError((_) => null));
    final old = peers.values.toList();
    peers.clear();
    for (final peer in old) {
      peer._lost();
    }
  }

  @override
  void start() => unawaited(_run());
  Future<void> _run() async {
    if (!active) return;
    try {
      var expired = false;
      final socket = await dial(url)
          .then((socket) {
            if (expired || !active) unawaited(socket.close());
            return socket;
          })
          .timeout(
            const Duration(seconds: 12),
            onTimeout: () {
              expired = true;
              throw TimeoutException('relay');
            },
          );
      if (!active || socket.protocol != 'mqtt') {
        unawaited(socket.close());
        throw const FormatException();
      }
      _socket = socket;
      socket.add(
        _packet(16, [
          ..._string('MQTT'),
          4,
          2,
          0,
          90,
          ..._string('m${hex(random(10))}'),
        ]),
      );
      final topics = <String, _FixturePeer>{};
      final pending = <int, _FixturePeer>{};
      var accepted = false;
      var ping = false;
      var ticks = 0;
      _watch = Timer.periodic(const Duration(seconds: 40), (_) {
        if (!active ||
            !accepted ||
            ping ||
            pending.isNotEmpty ||
            socket.readyState != WebSocket.open) {
          unawaited(socket.close());
          return;
        }
        ping = true;
        socket.add(Uint8List.fromList([192, 0]));
        if (++ticks % 4 == 0) {
          for (final peer in peers.values) {
            peer.probe();
          }
        }
      });
      await for (final (type, data) in mqttPackets(
        socket,
      ).timeout(const Duration(seconds: 95))) {
        if (!active || _socket != socket) break;
        if (!accepted) {
          if (type != 32 || !equal(data, [0, 0])) throw const FormatException();
          accepted = true;
          var id = 0;
          for (final c in contacts) {
            if (!c.allowed()) continue;
            final peer = _FixturePeer._(this, c);
            topics[peer._inbox] = peer;
            peers[c.id] = peer;
            pending[++id] = peer;
            socket.add(
              _packet(130, [id >> 8, id & 255, ..._string(peer._inbox), 0]),
            );
          }
        } else if (type == 144 && data.length == 3) {
          final peer = pending.remove(data[0] * 256 + data[1]);
          if (peer == null || data[2] != 0) throw const FormatException();
          peer.probe();
        } else if (type == 208 && data.isEmpty) {
          ping = false;
          _failures = 0;
        } else if (type == 48 && data.length > 2) {
          final end = 2 + data[0] * 256 + data[1];
          if (end > data.length || end > 96) continue;
          final peer = topics[String.fromCharCodes(data, 2, end)];
          peer?._accept(Uint8List.sublistView(data, end));
        }
      }
    } catch (_) {
      // No direct fallback, credentials, topics or packet contents in logs.
    } finally {
      _reset();
      if (active) {
        final seconds = min(120, 2 << min(6, _failures++));
        _retry = Timer(
          Duration(seconds: seconds, milliseconds: Random().nextInt(1000)),
          start,
        );
      }
    }
  }

  bool _publish(String topic, Uint8List data) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open || _closed) {
      return false;
    }
    socket.add(_packet(48, [..._string(topic), ...data]));
    return true;
  }
}

class _FixturePeer implements RelayPeer {
  _FixturePeer._(this.bus, this.contact);
  // Local source of an authenticated receipt. Never read a provider label
  // from a message or infer it from the most recent outbound attempt.
  @override
  String? get provider => switch (bus.url) {
    'fixture-emqx.invalid' => 'EMQX',
    'fixture-hivemq.invalid' => 'HiveMQ',
    _ => null,
  };

  final _FixtureBus bus;
  @override
  final RelayContact contact;
  Uint8List _derive(String label, bool outgoing) => Uint8List.fromList(
    Hmac(sha256, contact.key)
        .convert(
          utf8(
            'Messenger/mqtt/1/${bus.url}/$label/${contact.first == outgoing ? 1 : 0}',
          ),
        )
        .bytes,
  );
  late final _inbox = 'msgr1/${b64url(_derive("topic", false))}';
  late final _outbox = 'msgr1/${b64url(_derive("topic", true))}';
  late final _rx = _derive('key', false);
  late final _tx = _derive('key', true);
  final _session = random(16);
  Uint8List? _remote, _probed;
  Uint8List? _challenge;
  final _seen = <String>{};
  bool _live = false;
  Timer? _proofDeadline;
  final _failureAge = Stopwatch();
  @override
  bool get degraded =>
      _failureAge.isRunning &&
      _failureAge.elapsed < const Duration(seconds: 60);

  @override
  void deliveryResult(bool stored) {
    _failureAge.stop();
    _failureAge.reset();
    if (!stored && connected) {
      _failureAge.start();
      if (_challenge == null) probe();
    }
  }

  int _pending = 0;
  Future<void> _work = Future.value();
  bool get _enabled => bus.peers[contact.id] == this && contact.allowed();
  @override
  bool get connected => _live && _enabled;

  void _lost() {
    _proofDeadline?.cancel();
    if (!_live) return;
    _live = false;
    bus.changed(this);
  }

  void probe() {
    if (!_enabled) return;
    if (_live) {
      _proofDeadline?.cancel();
      _proofDeadline = Timer(const Duration(seconds: 15), _lost);
    }
    _challenge = random(16);
    unawaited(_write([0, ..._session, ..._challenge!]));
  }

  Future<bool> _write(List<int> clear) async {
    if (!_enabled) return false;
    try {
      final nonce = random(12);
      final cipher = await gcmSeal(_tx, nonce, utf8(_outbox), clear);
      return _enabled && bus._publish(_outbox, concat([nonce, cipher]));
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> send(Uint8List sealed) async {
    if (!connected ||
        sealed.isEmpty ||
        sealed.first != 1 ||
        sealed.length > 128 * 1024) {
      return false;
    }
    return _write([3, ..._remote!, ...sealed]);
  }

  void _accept(Uint8List data) {
    if (!_enabled || data.length < 45 || _pending >= 32) return;
    _pending++;
    _work = _work.then((_) async {
      try {
        if (!_enabled) return;
        final nonce = data.sublist(0, 12);
        final id = hex(nonce);
        if (_seen.contains(id)) return;
        final bytes = await gcmOpen(_rx, nonce, utf8(_inbox), data.sublist(12));
        if (!_enabled || bytes.length < 17) return;
        if (_seen.length >= 512) _seen.remove(_seen.first);
        _seen.add(id);
        final session = bytes.sublist(1, 17);
        if (bytes.first == 0 && bytes.length == 33) {
          if (_probed == null || !equal(_probed!, session)) {
            _probed = session;
            if (_remote != null && !equal(_remote!, session)) _lost();
            _challenge = random(16);
            await _write([0, ..._session, ..._challenge!]);
          }
          await _write([1, ..._session, ...bytes.sublist(17)]);
        } else if (bytes.first == 1 &&
            bytes.length == 33 &&
            _challenge != null &&
            equal(_challenge!, bytes.sublist(17))) {
          _proofDeadline?.cancel();
          _challenge = null;
          final fresh = !_live || _remote == null || !equal(_remote!, session);
          _remote = session;
          _live = true;
          if (fresh) bus.changed(this);
        } else if (bytes.first == 3 &&
            bytes.length > 17 &&
            bytes[17] == 1 &&
            equal(session, _session) &&
            connected) {
          await contact.receive(this, bytes.sublist(17));
        }
      } catch (_) {
        // Ignore invalid envelopes without poisoning the per-peer queue.
      } finally {
        _pending--;
      }
    });
  }
}
