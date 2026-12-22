import 'package:flutter/services.dart';

/// The native service reports only its own loopback listener after bootstrap.
/// No user-supplied host, fixed port or direct fallback is accepted.
abstract interface class TorGateway {
  Future<int?> poll();
  Future<void> stop();
}

class AndroidTor implements TorGateway {
  const AndroidTor();
  static const _channel = MethodChannel('messenger/tor');
  @override
  Future<int?> poll() =>
      _channel.invokeMethod<int>('poll').timeout(const Duration(seconds: 6));
  @override
  Future<void> stop() =>
      _channel.invokeMethod<void>('stop').timeout(const Duration(seconds: 6));
}
