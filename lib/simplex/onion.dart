import 'dart:typed_data';

/// Compatibility contract for historical integration tests. No production
/// implementation, listener or SOCKS client is installed.
typedef LegacyReceiver = Future<Uint8List?> Function(String, Uint8List);

abstract interface class LegacyLink {
  int get peerCount;
  int get cooling;
  bool get ready;
  bool get closed;
  void networkChanged();
  void close();
  void forget(String id);
  Future<void> start(Future<String?> Function(int) publish);
  String? offer(String peer);
  void learn(String peer, Object? value);
  bool hasRoute(String peer);
  Future<bool> attempt(String peer, Future<bool> Function() deliver);
  Future<Uint8List?> exchange(String peer, int port, Uint8List packet);
}
