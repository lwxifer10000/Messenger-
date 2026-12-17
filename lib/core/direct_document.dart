import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../util/document_name.dart';
import '../util/byte_encoding.dart';

const documentChannel = MethodChannel('messenger/documents');
const otherFileMax = 2000000000;
const inlineFileMax = 20 * 1024 * 1024;

bool permitsStream(int bytes, Object? medium) =>
    bytes > inlineFileMax &&
    switch (medium) {
      'wifi-direct' || 'wifi-aware' || 'lan' => true,
      'ble' || 'l2cap' => bytes <= otherFileMax,
      _ => false,
    };

class TransferOffer {
  TransferOffer(
    this.peer,
    this.name,
    this.size,
    this._key,
    this.id, {
    this.token,
  });
  final String peer, name, id;
  final int size;
  final Uint8List _key;
  final String? token;
  bool get incoming => token == null;
  bool started = false;
  int done = 0;
  String? outcome;
}

/// Only one foreground document can own the Android picker and link at a time.
/// No URI, ephemeral key or authorization to write is persisted.
class DirectDocuments extends ChangeNotifier {
  DirectDocuments(this.route, this.signal, this.alert);
  final String? Function(String peer, int bytes) route;
  final Future<void> Function(
    String peer,
    String node,
    Map<String, Object?> body,
  )
  signal;
  final void Function(String peer) alert;
  TransferOffer? current;
  Timer? _timer;

  bool stage(String peer, String name, int size, String token) {
    if (current?.outcome == null && current != null ||
        token.isEmpty ||
        size <= inlineFileMax ||
        route(peer, size) == null) {
      return false;
    }
    current = TransferOffer(
      peer,
      documentName(name),
      size,
      random(32),
      hex(random(16)),
      token: token,
    );
    notifyListeners();
    return true;
  }

  void receive(String peer, Map<String, Object?> data) {
    final id = data['id'];
    if (id is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) return;
    if (data['t'] == 'fileStop') {
      if (current?.peer == peer &&
          current?.id == id &&
          current?.outcome == null) {
        cancel(remote: true);
      }
      return;
    }
    if (current != null && current?.outcome == null) return;
    final size = data['size'], ts = data['ts'], encoded = data['key'];
    if (data['t'] != 'fileOffer' ||
        size is! int ||
        size <= inlineFileMax ||
        ts is! int ||
        (DateTime.now().millisecondsSinceEpoch - ts).abs() > 180000 ||
        encoded is! String ||
        encoded.length > 48 ||
        route(peer, size) == null) {
      return;
    }
    Uint8List key;
    try {
      key = unb64(encoded);
    } catch (_) {
      return;
    }
    if (key.length != 32) return;
    final offer = TransferOffer(
      peer,
      documentName(data['name']),
      size,
      key,
      id,
    );
    current = offer;
    _timer = Timer(const Duration(minutes: 3), () {
      if (identical(current, offer) && !offer.started) cancel();
    });
    notifyListeners();
    alert(peer);
  }

  Future<void> start(TransferOffer offer) async {
    if (!identical(current, offer) || offer.started || offer.outcome != null) {
      return;
    }
    _timer?.cancel();
    offer.started = true;
    notifyListeners();
    final node = route(offer.peer, offer.size);
    var success = false;
    try {
      if (node == null) return;
      documentChannel.setMethodCallHandler((call) async {
        final n = call.arguments;
        if (call.method == 'progress' &&
            identical(current, offer) &&
            n is int &&
            n >= 0 &&
            n <= offer.size) {
          offer.done = n;
          notifyListeners();
        }
      });
      final result = documentChannel
          .invokeMethod<bool>(offer.incoming ? 'saveStream' : 'sendStream', {
            'node': node,
            'size': offer.size,
            'name': offer.name,
            'token': offer.token,
            'key': offer._key,
          })
          .then((ok) => ok == true, onError: (Object _) => false);
      if (!offer.incoming) {
        await signal(offer.peer, node, {
          't': 'fileOffer',
          'id': offer.id,
          'size': offer.size,
          'name': offer.name,
          'key': b64(offer._key),
          'ts': DateTime.now().millisecondsSinceEpoch,
        });
      }
      success = await result;
    } catch (_) {
      await _stop();
    } finally {
      if (identical(current, offer)) {
        documentChannel.setMethodCallHandler(null);
        offer._key.fillRange(0, offer._key.length, 0);
        offer.outcome = success
            ? (offer.incoming ? 'documentSaved' : 'status_delivered')
            : 'streamInterrupted';
        if (!success) _decline(offer);
        notifyListeners();
      }
    }
  }

  void _decline(TransferOffer offer) {
    final node = route(offer.peer, offer.size);
    if (node != null && (offer.incoming || offer.started)) {
      unawaited(
        signal(offer.peer, node, {
          't': 'fileStop',
          'id': offer.id,
        }).catchError((Object _) {}),
      );
    }
  }

  Future<void> _stop() async {
    try {
      await documentChannel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  void cancel({bool remote = false}) {
    final offer = current;
    if (offer == null) return;
    current = null;
    _timer?.cancel();
    if (offer.started) documentChannel.setMethodCallHandler(null);
    if (offer.outcome == null) {
      unawaited(_stop());
      if (!remote) _decline(offer);
    }
    offer._key.fillRange(0, offer._key.length, 0);
    notifyListeners();
  }
}
