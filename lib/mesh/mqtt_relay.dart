import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../util/byte_encoding.dart';

/// Explicit TLS only. No URLs, credentials, wildcards or discovery.
class RelayAddress {
  const RelayAddress._(this.host, this.port);
  final String host;
  final int port;
  static RelayAddress parse(String input) {
    final parts = input.trim().toLowerCase().split(':');
    final host = parts.first;
    final port = parts.length == 1 ? 8883 : int.tryParse(parts.last);
    final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
    if (parts.length > 2 ||
        host.length > 253 ||
        !host.split('.').every(label.hasMatch) ||
        (parts.length == 2 && !RegExp(r'^[0-9]{1,5}$').hasMatch(parts.last)) ||
        port == null ||
        port < 1 ||
        port > 65535) {
      throw const FormatException('relay address');
    }
    return RelayAddress._(host, port);
  }

  @override
  String toString() => '$host:$port';
}

typedef RelayInput = void Function(String topic, Uint8List payload);
typedef RelayDial =
    Future<RelayWire> Function(
      RelayAddress endpoint,
      List<String> topics,
      RelayInput input,
      void Function() disconnected,
    );

abstract interface class RelayWire {
  void publish(String topic, Uint8List payload);
  void close();
}

Uint8List _field(String text) {
  final b = utf8(text);
  if (b.length > 65535) throw const FormatException();
  return concat([
    [b.length >> 8, b.length & 255],
    b,
  ]);
}

const _maximum = 68 * 1024;
Uint8List mqttFrame(int type, List<int> body) {
  var n = body.length;
  if (n > _maximum) throw const FormatException('frame too long');
  final head = [type];
  do {
    final digit = n & 127;
    n >>= 7;
    head.add(digit | (n > 0 ? 128 : 0));
  } while (n > 0);
  return concat([head, body]);
}

/// MQTT 3.1.1 TCP stream. Never allocate a broker-supplied unbounded size.
class MqttFrames {
  MqttFrames(this.onFrame);
  final void Function(int, Uint8List) onFrame;
  int _header = -1, _size = 0, _shift = 0, _offset = 0;
  Uint8List? _data;
  void add(Uint8List bytes) {
    int i = 0;
    while (i < bytes.length) {
      if (_header < 0) {
        _header = bytes[i++];
        continue;
      }
      if (_data == null) {
        final b = bytes[i++];
        _size |= (b & 127) << _shift;
        if (_size > _maximum ||
            (_shift == 14 && b >= 128) ||
            (_shift > 0 && b == 0)) {
          throw const FormatException('MQTT length');
        }
        if (b >= 128) {
          _shift += 7;
          continue;
        }
        _data = Uint8List(_size);
      }
      final n = (_size - _offset).clamp(0, bytes.length - i);
      _data!.setRange(_offset, _offset + n, bytes, i);
      _offset += n;
      i += n;
      if (_offset == _size) {
        final packet = _data!, type = _header;
        _data = null;
        _header = -1;
        _shift = _size = _offset = 0;
        onFrame(type, packet);
      }
    }
  }
}

abstract interface class MonitoredRelay implements RelayWire {
  void check({required bool publishing, bool urgent = false});
}

/// The broker's 55-second presence tick also covers MQTT's 60-second
/// keepalive. Only an unanswered ping needs a separate timer.
class RelayHealth {
  RelayHealth(this.ping, this.fail, this.clock) : _lastInput = clock();
  final void Function() ping, fail;
  final int Function() clock;
  int _lastInput;
  Timer? _deadline;
  int? _due;
  bool _closed = false;

  void heard({bool pong = false}) {
    _lastInput = clock();
    if (pong) {
      _deadline?.cancel();
      _deadline = null;
      _due = null;
    }
  }

  void check({required bool publishing, bool urgent = false}) {
    if (_closed) return;
    final now = clock();
    final pending = _due;
    if (pending == null &&
        !urgent &&
        publishing &&
        now - _lastInput < 58000 &&
        now >= _lastInput) {
      return;
    }
    final wait = urgent ? 4000 : 10000;
    if (pending != null && pending <= now + wait) return;
    _deadline?.cancel();
    _due = now + wait;
    _deadline = Timer(Duration(milliseconds: wait), _timeout);
    if (pending != null) return;
    try {
      ping();
    } catch (_) {
      _timeout();
    }
  }

  void _timeout() {
    if (_closed) return;
    close();
    fail();
  }

  void close() {
    _closed = true;
    _deadline?.cancel();
  }
}

/// One clean session per endpoint. No retained messages or broker-side queue.
/// A successful SUBACK is connectivity only, never a delivery receipt.
class MqttRelay implements MonitoredRelay {
  int _audioWrites = 0;
  bool _videoWrite = false;

  // QoS 0, no retain. Never grow the TLS write buffer indefinitely if Android
  // has just lost its default network. Voice can pass a pending video write.
  bool publishLive(String topic, Uint8List payload, bool video) {
    if (_closed ||
        (video ? _videoWrite || _audioWrites > 1 : _audioWrites >= 4)) {
      return false;
    }
    publish(topic, payload);
    if (video) {
      _videoWrite = true;
    } else {
      _audioWrites++;
    }
    unawaited(_drain(video));
    return true;
  }

  Future<void> _drain(bool video) async {
    try {
      await socket.flush().timeout(const Duration(seconds: 3));
    } catch (_) {
      close();
    } finally {
      if (video) {
        _videoWrite = false;
      } else {
        _audioWrites--;
      }
    }
  }

  MqttRelay._(this.socket, this.topics, this.input, this.disconnected);
  final SecureSocket socket;
  final List<String> topics;
  final RelayInput input;
  final void Function() disconnected;
  final _ready = Completer<void>();
  bool _closed = false, _connected = false;
  final _clock = Stopwatch()..start();
  late final _health = RelayHealth(
    () => socket.add([0xc0, 0]),
    close,
    () => _clock.elapsedMilliseconds,
  );

  @override
  void check({required bool publishing, bool urgent = false}) {
    if (!_closed && _ready.isCompleted) {
      _health.check(publishing: publishing, urgent: urgent);
    }
  }

  static Future<MqttRelay> connect(
    RelayAddress endpoint,
    List<String> topics,
    RelayInput input,
    void Function() disconnected, {
    SecurityContext? context,
  }) async {
    if (topics.isEmpty || topics.length > 512) throw const FormatException();
    final socket = await SecureSocket.connect(
      endpoint.host,
      endpoint.port,
      context: context,
      timeout: const Duration(seconds: 12),
    );
    // Send short voice packets without waiting for another TCP segment.
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } on SocketException {
      // The TLS connection is usable even if the option isn't available.
    }
    final relay = MqttRelay._(socket, topics, input, disconnected);
    final frames = MqttFrames(relay._packet);
    socket.listen(
      (bytes) {
        if (relay._closed) return;
        try {
          frames.add(bytes);
        } catch (_) {
          relay.close();
        }
      },
      onDone: relay.close,
      onError: (_) => relay.close(),
      cancelOnError: true,
    );
    unawaited(
      socket.done.then<void>(
        (_) => relay.close(),
        onError: (_) => relay.close(),
      ),
    );
    try {
      socket.add(
        mqttFrame(
          0x10,
          concat([
            _field('MQTT'),
            [4, 2, 0, 60],
            _field('m${hex(random(11))}'),
          ]),
        ),
      );
      await relay._ready.future.timeout(const Duration(seconds: 12));
      if (relay._closed) throw const SocketException('MQTT closed');
      return relay;
    } catch (_) {
      relay.close();
      rethrow;
    }
  }

  void _packet(int type, Uint8List data) {
    if (_closed) return;
    if (!_connected) {
      if (type != 0x20 || !equal(data, [0, 0])) {
        throw const FormatException('CONNACK');
      }
      _connected = true;
      socket.add(
        mqttFrame(
          0x82,
          concat([
            [0, 1],
            for (final topic in topics) ...[
              _field(topic),
              [0],
            ],
          ]),
        ),
      );
      return;
    }
    if (!_ready.isCompleted) {
      if (type != 0x90 ||
          data.length != 2 + topics.length ||
          data[0] != 0 ||
          data[1] != 1 ||
          data.skip(2).any((q) => q != 0)) {
        throw const FormatException('SUBACK');
      }
      _ready.complete();
      _health.heard();
      return;
    }
    if (type == 0xd0 && data.isEmpty) {
      _health.heard(pong: true);
      return;
    }
    if (type == 0x31) return; // Ignore retained publications.
    if (type != 0x30 || data.length < 3) throw const FormatException('PUBLISH');
    final n = (data[0] << 8) | data[1];
    if (n == 0 || n > 128 || n + 2 >= data.length) return;
    final topic = unutf8(Uint8List.sublistView(data, 2, n + 2));
    if (topics.contains(topic)) {
      _health.heard();
      input(topic, Uint8List.sublistView(data, n + 2));
    }
  }

  @override
  void publish(String topic, Uint8List payload) {
    if (_closed || !_ready.isCompleted) {
      throw const SocketException('MQTT unavailable');
    }
    try {
      socket.add(mqttFrame(0x30, concat([_field(topic), payload])));
    } catch (_) {
      close();
      rethrow;
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _health.close();
    socket.destroy();
    if (!_ready.isCompleted) {
      _ready.complete();
    } else {
      disconnected();
    }
  }
}
