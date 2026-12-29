import 'dart:typed_data';

import 'direct_peer.dart';

/// Test transport injection. No provider, address or dialer is bundled.
abstract interface class DeliveryAdapter {
  int get slots;
  RelayBus create(int index, List<RelayContact> contacts, void Function(RelayPeer) changed);
}

abstract interface class RelayBus {
  List<RelayContact> get contacts;
  Map<String, RelayPeer> get peers;
  void start();
  void close();
}

abstract interface class RelayPeer implements SealedLink {
  RelayContact get contact;
  String? get provider;
  bool get degraded;
  void deliveryResult(bool stored);
}

class RelayContact {
  RelayContact(this.id, this.key, this.first, this.allowed, this.receive);
  final String id;
  final Uint8List key;
  final bool first;
  final bool Function() allowed;
  final Future<void> Function(SealedLink, Uint8List) receive;
}
