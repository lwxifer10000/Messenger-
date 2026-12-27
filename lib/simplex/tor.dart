import 'package:flutter/services.dart';

/// The native service reports only its own loopback listener after bootstrap.
/// No user-supplied host, fixed port or direct fallback is accepted.
abstract interface class TorGateway {
  Future<int?> poll();
  Future<void> stop();
}

abstract interface class TorProgress {
  Future<int?> bootstrapProgress();
}

abstract interface class TorBinding {
  Future<int?> bindingId(int verifiedPort);
}

class AndroidTor implements TorExtensions, TorProgress, TorBinding {
  @override
  Future<int?> bindingId(int verifiedPort) => _channel
      .invokeMethod<int>('binding', verifiedPort)
      .timeout(const Duration(seconds: 2));

  @override
  Future<int?> bootstrapProgress() => _channel
      .invokeMethod<int>('progress')
      .timeout(const Duration(seconds: 2));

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

// A late control reply must not rotate bridges or stop a newer circuit.
// Invalidation leaves the bootstrap deadline and backoff intact.
mixin _PollOwner {
  int _revision = 0;
  void invalidatePending() => _revision++;
}

/// A bound service can have a working control socket but no usable circuit.
/// Poll before recycling so a delayed sync never kills a newly ready service.
class TorBootstrap with _PollOwner {
  String? _network;
  int? _since;
  int _resume = 0;
  int _failures = 0;
  int _progress = 0;
  int _extra = 0;

  Future<int?> poll(TorGateway gateway, int time, String network) async {
    final ticket = ++_revision;
    if (_network != network) {
      _network = network;
      // A route callback changes the network, not the running Tor process.
      // Keep its deadline so flapping cannot postpone recovery indefinitely.
      _failures = _resume = 0;
    }
    if (time < _resume) return null;
    _since ??= time;
    int? port;
    var controlFailed = false;
    final deadline = _extra == 0 ? 180000 : 60000;
    try {
      port = await gateway.poll();
    } on Exception {
      if (ticket != _revision) return null;
      if (time - _since! < deadline) rethrow;
      controlFailed = true;
    }
    if (ticket != _revision) return null;
    if (port != null && port > 0 && port <= 65535) {
      _since = null;
      _failures = _progress = _extra = 0;
      return port;
    }
    if (time - _since! >= deadline) {
      // Avoid tearing down a slow directory download. Never extend a
      // stalled handshake, failed control request or completed bootstrap.
      if (!controlFailed && gateway is TorProgress && _extra < 2) {
        try {
          final value = await (gateway as TorProgress).bootstrapProgress();
          if (ticket != _revision) return null;
          if (value != null &&
              value >= 15 &&
              value < 100 &&
              value > _progress) {
            _progress = value;
            _extra++;
            _since = time;
            return null;
          }
        } on Exception {
          // No proof of progress. Continue with normal recovery.
        }
      }
      if (ticket != _revision) return null;
      await gateway.stop();
      if (ticket != _revision) return null;
      _progress = _extra = 0;
      _since = null;
      _resume = time + (30000 << _failures);
      if (_failures < 4) _failures++;
    }
    return null;
  }
}

/// Back off between complete rounds. Only try opted-in bridge transports.
class BridgeCycle with _PollOwner {
  final _preferred = <String, String>{};
  String? _network;
  String? _kind;
  final _attempted = <String>{};
  int? _since;
  int _resume = 0;
  int _rounds = 0;
  String? active;
  int _highWater = 0;
  int _extensions = 0;
  Future<int?> poll(
    TorExtensions gateway,
    int time,
    String web, {
    String network = 'other',
    bool snowflake = false,
  }) async {
    final ticket = ++_revision;
    // Only coarse transport types are remembered, until the profile stops.
    final changedNetwork = _network != network;
    if (changedNetwork) {
      _network = network;
      _resume = 0;
      _rounds = 0;
      _attempted.clear();
      // A route callback does not restart the native transport. Keep the
      // current deadline and extension budget until the transport changes.
    }
    if (time < _resume) return null;
    final kinds = [
      if (web.isNotEmpty) 'webtunnel',
      'obfs4',
      if (snowflake) 'snowflake',
      'meek_lite',
    ];
    if (!kinds.contains(_preferred[network])) _preferred.remove(network);
    final preferred = _preferred[network];
    // Do not tear down a working circuit on a route callback. If still
    // bootstrapping, resume the last working bridge for the new network.
    final usePreferred =
        changedNetwork &&
        active == null &&
        preferred != null &&
        preferred != _kind;
    if (_kind != null && (!kinds.contains(_kind) || usePreferred)) {
      await gateway.stop();
      if (ticket != _revision) return null;
      _kind = null;
      active = null;
      _since = null;
    }
    _kind ??= preferred ?? kinds.first;
    if (_since == null) {
      _highWater = _extensions = 0;
      _since = time;
    }
    final kind = _kind!;
    var configFailed = false;
    var pollFailed = false;
    int? port;
    try {
      port = await gateway.bridge(kind, kind == 'webtunnel' ? web : '');
    } on Exception catch (error) {
      if (ticket != _revision) return null;
      active = null;
      // tor_config means that preparation failed before binding Tor.
      // No running transport can make progress in this attempt.
      pollFailed = true;
      configFailed = error is PlatformException && error.code == 'tor_config';
      if (!configFailed && time - _since! < 90000) rethrow;
      // A broken transport must not prevent rotation at the deadline.
    }
    if (ticket != _revision) return null;
    if (port != null && port > 0 && port <= 65535) {
      active = kind;
      _preferred[network] = kind;
      _attempted.clear();
      _since = null;
      _rounds = 0;
      return port;
    }
    active = null;
    if (configFailed || time - _since! >= 90000) {
      // A transport connection alone (1–14%) is not a usable Tor circuit.
      // Grant up to two extra windows only for advancing directory bootstrap.
      // A stale progress sample cannot extend a failed control request.
      if (!pollFailed && gateway is TorProgress && _extensions < 2) {
        try {
          final progress = await (gateway as TorProgress).bootstrapProgress();
          if (ticket != _revision) return null;
          if (progress != null &&
              progress >= 15 &&
              progress < 100 &&
              progress > _highWater) {
            _highWater = progress;
            _extensions++;
            _since = time;
            return null;
          }
        } on Exception {
          // A missing progress report must not prevent bridge rotation.
        }
      }
      if (ticket != _revision) return null;
      await gateway.stop();
      if (ticket != _revision) return null;
      _since = null;
      final previous = _preferred.remove(network);
      // A preferred bridge can jump backwards in the rotation after a
      // handover. Count distinct failures, not positions in the list.
      _attempted.add(kind);
      final exhausted = kinds.every(_attempted.contains);
      if (exhausted) _attempted.clear();
      final index = kinds.indexOf(kind);
      _kind =
          previous != null &&
              previous != kind &&
              kinds.contains(previous) &&
              !_attempted.contains(previous)
          ? previous
          : Iterable.generate(
              kinds.length,
              (i) => kinds[(index + i + 1) % kinds.length],
            ).firstWhere((candidate) => !_attempted.contains(candidate));
      _resume = time + (exhausted ? 30000 << _rounds : 3000);
      if (exhausted && _rounds < 4) _rounds++;
      return null;
    }
    return null;
  }
}
