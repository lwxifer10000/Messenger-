import 'package:flutter/services.dart';

/// The native service reports only its own loopback listener after bootstrap.
/// No user-supplied host, fixed port or direct fallback is accepted.
abstract interface class TorGateway {
  Future<int?> poll();
  Future<void> stop();
}

class AndroidTor implements TorExtensions {
  const AndroidTor();
  @override
  Future<int?> bridge(String kind, String line) => _channel
      .invokeMethod<int>('bridge', {'kind': kind, 'line': line})
      .timeout(const Duration(seconds: 6));
  @override
  Future<String?> publish(int port) => _channel
      .invokeMethod<String>('onion', port)
      .timeout(const Duration(seconds: 6));
  static const _channel = MethodChannel('messenger/tor');
  @override
  Future<int?> poll() =>
      _channel.invokeMethod<int>('poll').timeout(const Duration(seconds: 6));
  @override
  Future<void> stop() =>
      _channel.invokeMethod<void>('stop').timeout(const Duration(seconds: 6));
}

abstract interface class TorExtensions implements TorGateway {
  Future<int?> bridge(String kind, String line);
  Future<String?> publish(int port);
}

/// Back off between complete rounds. Only try opted-in bridge transports.
class BridgeCycle {
  final _preferred = <String, String>{};
  String? _network;
  String? _kind;
  int _misses = 0;
  int? _since;
  int _resume = 0;
  int _rounds = 0;
  String? active;
  Future<int?> poll(
    TorExtensions gateway,
    int time,
    String web, {
    String network = 'other',
    bool snowflake = false,
  }) async {
    // Only coarse transport types are remembered, until the profile stops.
    if (_network != network) {
      _network = network;
      _resume = 0;
      _rounds = 0;
      _misses = 0;
      _since = null;
    }
    if (time < _resume) return null;
    final kinds = [
      if (web.isNotEmpty) 'webtunnel',
      'obfs4',
      if (snowflake) 'snowflake',
    ];
    if (_kind != null && !kinds.contains(_kind)) {
      await gateway.stop();
      _kind = null;
      active = null;
      _since = null;
    }
    if (!kinds.contains(_preferred[network])) _preferred.remove(network);
    _kind ??= _preferred[network] ?? kinds.first;
    _since ??= time;
    if (time - _since! >= 90000) {
      await gateway.stop();
      _since = null;
      active = null;
      final previous = _preferred.remove(network);
      _kind = previous != null && previous != _kind && kinds.contains(previous)
          ? previous
          : kinds[(kinds.indexOf(_kind!) + 1) % kinds.length];
      _misses = (_misses + 1) % kinds.length;
      _resume = time + (_misses == 0 ? 30000 << _rounds : 3000);
      if (_misses == 0 && _rounds < 4) _rounds++;
      return null;
    }
    final kind = _kind!;
    final port = await gateway.bridge(kind, kind == 'webtunnel' ? web : '');
    if (port != null && port > 0 && port <= 65535) {
      active = kind;
      _preferred[network] = kind;
      _misses = 0;
      _since = null;
      _rounds = 0;
    } else {
      active = null;
    }
    return port;
  }
}
