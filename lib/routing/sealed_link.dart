import 'dart:typed_data';

/// Success means transport acceptance. Storage is confirmed by the peer.
abstract interface class SealedLink {
  bool get connected;
  Future<bool> send(Uint8List sealed);
}
