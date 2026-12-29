import 'dart:async';
import 'media_album.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../simplex/rtc.dart';
import '../util/document_name.dart';
import '../util/byte_encoding.dart';

const documentChannel = MethodChannel('messenger/documents');
const autoAttachmentMax = 100 * 1024 * 1024;
bool autoAttachmentAllowed(String name, int size) =>
    size > 0 &&
    size <= autoAttachmentMax &&
    !RegExp(
      r'\.(apk|apks|xapk|exe|bat|cmd|ps1|jar|js|scr|sh|msi|vbs|com|html?|svg|docm|xlsm|pptm)(\.|$)',
      caseSensitive: false,
    ).hasMatch(documentName(name));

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
    this.preview,
    this.durationMs,
    this.config,
    this.repair = false,
    this.photo = false,
    this.album,
    this.fileBatch,
    this.albumVideo = false,
  });
  final String peer, name, id;
  final int size;
  final Uint8List _key;
  final String? token;
  // Thumbnails are generated independently on each device.
  Uint8List? preview;
  int? durationMs;
  bool get video =>
      !photo &&
      RegExp(
        r'\.(mp4|mov|webm|mkv|m4v|3gp|avi)$',
        caseSensitive: false,
      ).hasMatch(name);
  final RtcOptions? config;
  bool get internet => config != null;
  late final String _localToken = hex(random(16));
  RtcLink? _link;
  bool _answered = false, _nativeReady = false;

  final bool repair, photo, albumVideo;
  final String? album;
  final Object? fileBatch;
  bool inHistory = false;
  bool automatic = false;
  bool askRead = false;
  bool readByPeer = false;
  bool _reported = false;
  bool _saving = false;
  bool recovering = false;
  final _clock = Stopwatch();
  int? _sampleTime;
  int _sampleOffset = 0;
  int bytesPerSecond = 0;
  int? get remainingSeconds => bytesPerSecond > 0 && done < size
      ? ((size - done) / bytesPerSecond).ceil()
      : null;

  void setRecovery(bool waiting) {
    recovering = waiting;
    _sampleTime = null;
    bytesPerSecond = 0;
  }

  void record(int offset, {int? elapsedMs}) {
    if (offset <= done || offset > size) return;
    done = offset;
    if (recovering) setRecovery(false);
    final ms = elapsedMs ?? _clock.elapsedMilliseconds;
    final start = _sampleTime;
    if (start != null) {
      final interval = ms - start;
      if (interval < 750) return;
      final rate = (offset - _sampleOffset) * 1000 / interval;
      bytesPerSecond =
          (bytesPerSecond == 0 ? rate : (bytesPerSecond * 2 + rate) / 3)
              .round();
    }
    _sampleTime = ms;
    _sampleOffset = offset;
  }

  bool get incoming => token == null;
  bool started = false;
  int done = 0;
  String? outcome;
}

/// Only one foreground document can own the Android picker and link at a time.
/// No URI, ephemeral key or authorization to write is persisted.
class DirectDocuments extends ChangeNotifier {
  DirectDocuments(
    this.route,
    this.signal,
    this.alert, {
    this.autoAccept,
    this.storePrivate,
    this.storePhoto,
    this.readsAllowed,
    this.onVisible,
    this.alertPhoto,
    this.options,
    this.post,
    this.createLink,
    this.channel = documentChannel,
  });
  final bool Function(String peer)? autoAccept;
  final Future<bool> Function(TransferOffer, String, Uint8List)? storePrivate;
  final bool Function(String peer)? readsAllowed;
  final void Function(String peer, String id)? onVisible;

  void visible(TransferOffer f) {
    if (!identical(current, f) ||
        !f.incoming ||
        f.inHistory ||
        f.outcome != 'documentSaved' ||
        !f.askRead ||
        f._reported ||
        readsAllowed?.call(f.peer) != true) {
      return;
    }
    f._reported = true;
    onVisible?.call(f.peer, f.id);
  }

  void acceptRead(String peer, String id) {
    final f = current;
    if (f == null ||
        f.incoming ||
        !f.started ||
        !f.askRead ||
        f.peer != peer ||
        f.id != id ||
        f.readByPeer ||
        readsAllowed?.call(peer) != true) {
      return;
    }
    f.readByPeer = true;
    notifyListeners();
  }

  final MethodChannel channel;
  final Future<bool> Function(
    TransferOffer offer,
    String mime,
    Uint8List bytes,
  )?
  storePhoto;
  final RtcOptions? Function(String peer)? options;
  final Future<void> Function(String peer, Map<String, Object?> msg)? post;
  final RtcLink Function(String token)? createLink;
  bool preferInternet(String peer) =>
      route(peer, 1) == null && options?.call(peer) != null;
  bool get busy => current != null && current!.outcome == null;
  final _recent = <String>{};

  void cancelInternet([String? peer]) {
    if (current?.internet == true && (peer == null || current?.peer == peer)) {
      cancel(remote: true);
    }
  }

  bool _live(TransferOffer f) =>
      identical(current, f) && f.outcome == null && f.started;
  bool _permitted(TransferOffer f) =>
      f.internet && identical(options?.call(f.peer), f.config);

  Future<void> _sendControl(
    TransferOffer f,
    String kind, [
    Map<String, Object?>? body,
  ]) async {
    if (!_permitted(f)) throw StateError('unavailable');
    await post!(f.peer, {
      't': 'rtcFile',
      'v': 1,
      'k': kind,
      'id': f.id,
      'ts': DateTime.now().millisecondsSinceEpoch,
      ...?body,
    });
  }

  // This entry point is called only after Signal decryption and peer matching on SMP.
  void receiveInternet(String peer, Map<String, Object?> msg) {
    final id = msg['id'], ts = msg['ts'], k = msg['k'];
    if (msg['v'] != 1 ||
        msg['t'] != 'rtcFile' ||
        id is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
        ts is! int ||
        (DateTime.now().millisecondsSinceEpoch - ts).abs() > 180000) {
      return;
    }
    final key = '$peer/$id';
    if (k == 'invite') {
      if (busy || _recent.contains(key)) return;
      final config = options?.call(peer);
      if (config == null) return;
      _offer(peer, id, msg, config);
      return;
    }
    if (k == 'stop') _remember(key);
    final f = current;
    if (f == null ||
        f.peer != peer ||
        f.id != id ||
        f.outcome != null ||
        !_permitted(f)) {
      return;
    }
    if (k == 'stop') {
      cancel(remote: true);
      return;
    }
    final sdp = msg['sdp'];
    if (!f.started ||
        !f._nativeReady ||
        !validRtcSdp(sdp, direct: f.config?.direct == true)) {
      return;
    }
    if (k == 'accept' && !f.incoming && f._link == null) {
      unawaited(_negotiate(f, sdp as String));
    } else if (k == 'answer' && f.incoming && f._link != null && !f._answered) {
      f._answered = true;
      unawaited(
        f._link!.answer(sdp as String).catchError((Object _) {
          if (_live(f)) unawaited(_stop());
        }),
      );
    }
  }

  void _remember(String key) {
    if (_recent.length >= 128) _recent.remove(_recent.first);
    _recent.add(key);
  }

  Future<void> _negotiate(TransferOffer f, String? offer) async {
    if (!_live(f) || f._link != null) return;
    try {
      if (!_permitted(f)) throw StateError('route');
      final link = f._link = createLink!(f._localToken);
      final description = await link.start(f.config!, offer, (_) {}, (open) {
        if (!open && _live(f)) unawaited(_stop());
      });
      if (!_live(f)) return;
      if (!validRtcSdp(description, direct: f.config?.direct == true)) {
        throw const FormatException();
      }
      await _sendControl(f, offer == null ? 'accept' : 'answer', {
        'sdp': description,
      });
    } catch (_) {
      if (_live(f)) await _stop();
    }
  }

  Future<void> _ready(TransferOffer f) async {
    if (!_live(f) || !f.internet || f._nativeReady) return;
    f._nativeReady = true;
    if (f.incoming) {
      await _negotiate(f, null);
    } else {
      try {
        await _sendControl(f, 'invite', {
          'size': f.size,
          'name': f.name,
          'key': b64(f._key),
          'repair': 1,
          'photo': f.photo,
          if (f.askRead && readsAllowed?.call(f.peer) == true) 'askRead': true,
          'album': ?f.album,
          if (f.albumVideo) 'albumVideo': true,
        });
      } catch (_) {
        if (_live(f)) await _stop();
      }
    }
  }

  void _release(TransferOffer f, {bool saved = false}) {
    final link = f._link;
    f._link = null;
    f._clock.stop();
    f.setRecovery(false);
    _remember('${f.peer}/${f.id}');
    if (link != null) {
      // A receiver has just queued its last authenticated storage receipt.
      // Let SCTP flush before closing. A newer session cannot inherit this token.
      if (saved && f.incoming) {
        unawaited(Future<void>.delayed(const Duration(seconds: 3), link.close));
      } else {
        unawaited(link.close());
      }
    }
    f._key.fillRange(0, f._key.length, 0);
  }

  final String? Function(String peer, int bytes) route;
  final Future<void> Function(
    String peer,
    String node,
    Map<String, Object?> body,
  )
  signal;
  final void Function(String peer) alert;
  final void Function(String peer)? alertPhoto;
  TransferOffer? current;
  Timer? _timer;

  final _remaining = <TransferOffer>[];
  int get remaining => _remaining.length;
  void _clearQueue() {
    for (final item in _remaining) {
      unawaited(discard(item.token!));
      _release(item);
    }
    _remaining.clear();
  }

  bool stage(
    String peer,
    String name,
    int size,
    String token, {
    Uint8List? preview,
    int? durationMs,
    bool photo = false,
    String? album,
    Object? fileBatch,
  }) {
    album = albumTag(album);
    final first = current;
    final append =
        first != null &&
        busy &&
        !first.incoming &&
        !first.started &&
        first.peer == peer &&
        ((album != null &&
                first.album != null &&
                first.album!.substring(0, 32) == album.substring(0, 32)) ||
            (album == null &&
                first.album == null &&
                fileBatch != null &&
                identical(first.fileBatch, fileBatch))) &&
        remaining < 9;
    final local = route(peer, size);
    final config = local == null && size > 0 && size <= otherFileMax
        ? options?.call(peer)
        : null;
    if ((busy && !append) ||
        (album != null && config == null) ||
        token.isEmpty ||
        (config == null && (size <= inlineFileMax || local == null))) {
      return false;
    }
    final staged = TransferOffer(
      peer,
      documentName(name),
      size,
      random(32),
      hex(random(16)),
      token: token,
      fileBatch: fileBatch,
      album: album,
      albumVideo:
          album != null &&
          !photo &&
          size <= inlineFileMax &&
          name == 'Messenger.mp4' &&
          storePhoto != null,
      photo: photo && config != null && storePhoto != null,
      preview: preview,
      durationMs: durationMs,
      config: config,
      repair: true,
    );
    if (append) {
      _remaining.add(staged);
    } else {
      current = staged;
    }
    notifyListeners();
    return true;
  }

  void receive(String peer, Map<String, Object?> data) {
    final id = data['id'];
    if (id is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) return;
    if (data['t'] == 'fileStop') {
      _remember('$peer/$id');
      if (current?.internet == false &&
          current?.peer == peer &&
          current?.id == id &&
          current?.outcome == null) {
        cancel(remote: true);
      }
      return;
    }
    if (busy || data['t'] != 'fileOffer' || _recent.contains('$peer/$id')) {
      return;
    }
    _offer(peer, id, data, null);
  }

  void _offer(
    String peer,
    String id,
    Map<String, Object?> data,
    RtcOptions? config,
  ) {
    final size = data['size'], ts = data['ts'], encoded = data['key'];
    if (size is! int ||
        (config == null
            ? size <= inlineFileMax
            : size < 1 || size > otherFileMax) ||
        ts is! int ||
        (DateTime.now().millisecondsSinceEpoch - ts).abs() > 180000 ||
        encoded is! String ||
        encoded.length > 48 ||
        (config == null && route(peer, size) == null)) {
      return;
    }
    Uint8List key;
    try {
      key = unb64(encoded);
    } catch (_) {
      return;
    }
    if (key.length != 32) return;
    final album = config == null ? null : albumTag(data['album']);
    final offer = TransferOffer(
      peer,
      documentName(data['name']),
      size,
      key,
      id,
      config: config,
      album: album,
      albumVideo:
          album != null &&
          data['albumVideo'] == true &&
          data['photo'] == false &&
          data['name'] == 'Messenger.mp4' &&
          size <= inlineFileMax &&
          storePhoto != null,
      photo:
          config != null &&
          storePhoto != null &&
          (data['photo'] == true ||
              (!data.containsKey('photo') &&
                  RegExp(
                    r'\.(jpe?g|png|gif|webp|heic|heif|avif)$',
                    caseSensitive: false,
                  ).hasMatch(documentName(data['name'])))),
      repair: data['repair'] == 1,
    );
    offer.askRead = data['askRead'] == true && readsAllowed?.call(peer) == true;
    current = offer;
    _timer = Timer(const Duration(minutes: 3), () {
      if (identical(current, offer) && !offer.started) cancel();
    });
    notifyListeners();
    if (autoAccept?.call(peer) == true &&
        autoAttachmentAllowed(offer.name, offer.size) &&
        (offer.photo || offer.albumVideo || storePrivate != null)) {
      unawaited(start(offer, automatic: true));
    } else {
      (offer.photo ? alertPhoto ?? alert : alert)(peer);
    }
  }

  Future<bool> _photoReady(TransferOffer f, Object? args) async {
    if (!_live(f) ||
        !_permitted(f) ||
        !(f.photo || f.albumVideo) ||
        f.inHistory ||
        f._saving ||
        args is! Map ||
        args['file'] != f._localToken) {
      return false;
    }
    final path = args['path'], mime = args['mime'];
    if (path is! String ||
        mime is! String ||
        (f.albumVideo
            ? mime != 'video/mp4'
            : !const {
                'image/jpeg',
                'image/png',
                'image/webp',
                'image/gif',
              }.contains(mime))) {
      return false;
    }
    f._saving = true;
    try {
      final file = File(path);
      final length = await file.length();
      if (length <= 0 || length > inlineFileMax) return false;
      final bytes = await file.readAsBytes();
      if (!_live(f) || !_permitted(f) || bytes.length != length) return false;
      f.inHistory = await storePhoto!(f, mime, bytes);
      return f.inHistory;
    } catch (_) {
      return false;
    } finally {
      f._saving = false;
    }
  }

  Future<void> start(
    TransferOffer offer, {
    bool exportOriginal = false,
    bool automatic = false,
  }) async {
    if (!identical(current, offer) || offer.started || offer.outcome != null) {
      return;
    }
    if (automatic &&
        (!offer.incoming ||
            autoAccept?.call(offer.peer) != true ||
            !autoAttachmentAllowed(offer.name, offer.size))) {
      return;
    }
    _timer?.cancel();
    if (!offer.incoming) offer.askRead = readsAllowed?.call(offer.peer) == true;
    offer.automatic = automatic;
    offer.started = true;
    offer._clock.start();
    notifyListeners();
    var node = offer.internet ? null : route(offer.peer, offer.size);
    var success = false;
    try {
      // Wait only before consuming the picker token. Never replay a stream
      // whose final receipt might have been lost or switch its transport.
      if (!offer.incoming && !offer.internet && node == null && _live(offer)) {
        offer.setRecovery(true);
        notifyListeners();
        for (final ms in const [300, 700, 1500, 2500, 3000]) {
          await Future<void>.delayed(Duration(milliseconds: ms));
          if (!_live(offer)) {
            await discard(offer.token!);
            return;
          }
          node = route(offer.peer, offer.size);
          if (node != null) break;
        }
        offer.setRecovery(false);
        notifyListeners();
      }
      if (!_live(offer)) {
        if (!offer.incoming) await discard(offer.token!);
        return;
      }
      if (offer.internet ? !_permitted(offer) : node == null) {
        if (!offer.incoming) await discard(offer.token!);
        return;
      }
      final photo =
          (offer.photo || offer.albumVideo) &&
          !(offer.incoming && exportOriginal);
      final private = automatic && !photo;
      final localId = private ? hex(random(16)) : null;
      channel.setMethodCallHandler((call) async {
        if (call.method == 'privateReady') {
          final key = call.arguments;
          if (!private ||
              localId == null ||
              !_live(offer) ||
              offer._saving ||
              offer.inHistory ||
              key is! Uint8List ||
              key.length != 32 ||
              autoAccept?.call(offer.peer) != true) {
            return false;
          }
          offer._saving = true;
          try {
            return offer.inHistory = await storePrivate!(offer, localId, key);
          } finally {
            offer._saving = false;
          }
        }
        if (call.method == 'photoReady') {
          return photo &&
              (!automatic || autoAccept?.call(offer.peer) == true) &&
              await _photoReady(offer, call.arguments);
        }
        final n = call.arguments;
        if (call.method == 'streamReady' &&
            offer.internet &&
            n == offer._localToken) {
          unawaited(_ready(offer));
        }
        if (call.method == 'recovering' && _live(offer) && n is bool) {
          offer.setRecovery(n);
          notifyListeners();
        }
        if (call.method == 'progress' &&
            identical(current, offer) &&
            n is int &&
            n > offer.done &&
            n <= offer.size) {
          offer.record(n);
          notifyListeners();
        }
      });
      final result = channel
          .invokeMethod<bool>(
            offer.incoming
                ? (photo
                      ? 'receivePhoto'
                      : private
                      ? 'receivePrivate'
                      : 'saveStream')
                : 'sendStream',
            {
              'localId': ?localId,
              if (photo) 'photo': true,
              if (photo && offer.albumVideo) 'albumVideo': true,
              'node': node,
              if (offer.internet) 'file': offer._localToken,
              'size': offer.size,
              'name': offer.name,
              'token': offer.token,
              if (offer.incoming && offer.video) 'offerId': offer.id,
              'key': offer._key,
              'repair': offer.repair,
            },
          )
          .then((ok) => ok == true, onError: (Object _) => false);
      if (!offer.incoming && !offer.internet) {
        await signal(offer.peer, node!, {
          't': 'fileOffer',
          if (offer.askRead && readsAllowed?.call(offer.peer) == true)
            'askRead': true,
          'id': offer.id,
          'size': offer.size,
          'name': offer.name,
          'key': b64(offer._key),
          'repair': 1,
          'ts': DateTime.now().millisecondsSinceEpoch,
        });
      }
      success =
          await result &&
          (!(photo || private) || !offer.incoming || offer.inHistory);
    } catch (_) {
      await _stop();
    } finally {
      if (identical(current, offer)) {
        channel.setMethodCallHandler(null);
        _release(offer, saved: success);
        offer.outcome = success
            ? (offer.incoming ? 'documentSaved' : 'status_delivered')
            : (!offer.incoming && offer.done > 0
                  ? 'streamUnconfirmed'
                  : 'streamInterrupted');
        if (!success) {
          if (automatic) alert(offer.peer);
          _decline(offer);
          _clearQueue();
        } else if (!offer.incoming && _remaining.isNotEmpty) {
          final next = _remaining.removeAt(0);
          current = next;
          unawaited(start(next));
        }
        if (success && offer.incoming && offer.video && !offer.inHistory) {
          unawaited(_previewSaved(offer));
        }
        notifyListeners();
      }
    }
  }

  Future<void> _previewSaved(TransferOffer offer) async {
    try {
      final result = await channel
          .invokeMapMethod<String, Object?>('previewGallery', {
            'offerId': offer.id,
          })
          .timeout(const Duration(seconds: 8));
      if (!identical(current, offer) || offer.outcome != 'documentSaved') {
        return;
      }
      final frame = result?['frame'];
      if (frame is! Uint8List || frame.isEmpty || frame.length > 512 * 1024) {
        return;
      }
      offer.preview = frame;
      final duration = result?['durationMs'];
      if (duration is int && duration > 0) offer.durationMs = duration;
      notifyListeners();
    } catch (_) {
      // The file is already saved even if its provider cannot seek or decode.
    }
  }

  void _decline(TransferOffer offer) {
    if (offer.internet) {
      if (offer.incoming || offer._nativeReady) {
        unawaited(_sendControl(offer, 'stop').catchError((Object _) {}));
      }
      return;
    }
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

  Future<void> discard(String token) async {
    try {
      await channel.invokeMethod<void>('discardPick', {'token': token});
    } catch (_) {}
  }

  Future<void> _stop() async {
    try {
      await channel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  void cancel({bool remote = false}) {
    final offer = current;
    if (offer == null) return;
    _clearQueue();
    current = null;
    _timer?.cancel();
    if (offer.started) channel.setMethodCallHandler(null);
    if (offer.outcome == null) {
      unawaited(_stop());
      if (!remote) _decline(offer);
    }
    _release(offer);
    notifyListeners();
  }
}
