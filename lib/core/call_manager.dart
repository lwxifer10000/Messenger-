import 'dart:async';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/call_frame_encryption.dart';
import '../crypto/contact_card_codec.dart';
import '../util/byte_encoding.dart';
import '../util/js_compat.dart' as js;
import 'call_audio_engine.dart';
import 'app_state.dart';
import 'call_video.dart';

const _defaultTiming = <String, int>{
  'ring': 45000,
  'silence': 15000,
  'first': 30000,
  'hold': 2500,
  'stale': 120000,
  'warn': 4,
  'gone': 15000,
};
const _quiet = 0.003;
const _idLen = 8;
const _keyLen = 32;

Uint8List? _decode(Object? s, int len) {
  try {
    final b = unb64('$s');
    return b.length == len ? b : null;
  } catch (_) {
    return null;
  }
}

class _Call {
  _Call(this.peer, this.role, this.id) : idB64 = b64(id);

  final String peer;
  final int role;
  final Uint8List id;
  final String idB64;
  SecretKey? key;
  CallAudio? audio;
  int seq = 0;
  bool live = false;
  bool done = false;
  bool heard = false;
  int lastSeq = -1;
  int videoSeq = 0;
  bool videoCapable = false;
  bool hd = false;
  CallVideo? video;
  bool reconnecting = false;
  int lost = 0;
  int received = 0;
  int slowTicks = 0;
  int stable = 0;
  int bitrate = 0;
  int muteGeneration = 0;
  int lastRx = 0;
  int liveAt = 0;
  Timer? ringTimer;
  Timer? watch;
  int micQuiet = 0;
  int outQuiet = 0;
  int lastRecv = 0;
  bool fellBack = false;
  bool relayRinging = false;
  String? node;
  int goneAt = 0;
  int preferRelayUntil = 0;
}

class Calls {
  Calls({
    required this.state,
    required this.signal,
    required this.sendMedia,
    required this.hasNeighbor,
    required this.supported,
    required this.newAudio,
    required this.notify,
    required this.log,
    this.ensureMic = _noMic,
    this.camera,
    this.sendVideo,
    this.onStall,
    this.relayAlert,
    this.path,
    Map<String, int> timing = const {},
  }) : _t = {..._defaultTiming, ...timing};

  final RipploState state;
  final Future<bool> Function(String peer, Map<String, Object?> body) signal;
  final bool Function(String peer, Uint8List packet, String? node) sendMedia;
  final bool Function(String peer, String? node) hasNeighbor;
  final bool Function() supported;
  final Future<CallAudio> Function() newAudio;
  final Future<void> Function() ensureMic;
  final void Function(String peer) notify;
  final void Function(String peer, String reason, int ms) log;
  final Map<String, int> _t;
  _Call? _cur;
  final CallCamera? camera;
  final void Function(String peer)? onStall;
  final void Function(String peer, String id, String phase)? relayAlert;

  void _stopAlert(_Call c, String phase) {
    if (!c.relayRinging) return;
    c.relayRinging = false;
    relayAlert?.call(c.peer, c.idB64, phase);
  }

  void declineRelay(Object? peer, Object? id) {
    final c = _cur;
    if (c == null ||
        !c.relayRinging ||
        !_ringing ||
        c.peer != peer ||
        c.idB64 != id) {
      return;
    }
    hangup();
  }

  final Future<bool> Function(String peer, Uint8List packet, String? node)?
  sendVideo;
  final CallPath? Function(String peer, String? node)? path;
  CallVideo? get video => _cur?.video;
  final _recentOffers = <String, int>{};

  bool prefersRelay(String id) {
    final c = _cur;
    return c != null && c.peer == id && js.now() < c.preferRelayUntil;
  }

  String? _internetPath(_Call c) {
    final link = path?.call(c.peer, c.node);
    return isInternetCall(link) ? link!.medium : null;
  }

  static Future<void> _noMic() async {}

  void _set(Map<String, Object?> patch) =>
      state.call = {...?state.call, ...patch};

  bool get _ringing => state.call?.status == 'ringing';

  void _finish(_Call c, String reason, String? tell) {
    if (c.done) return;
    c.done = true;
    _stopAlert(c, reason == 'missed' ? 'missed' : 'closed');
    c.live = false;
    c.video?.close();
    c.ringTimer?.cancel();
    c.watch?.cancel();
    if (tell != null) {
      js.fire(signal(c.peer, {'t': 'call', 'k': tell, 'id': c.idB64}));
    }
    c.audio?.stop();
    final startedAt = state.call?.startedAt ?? 0;
    log(c.peer, reason, startedAt != 0 ? js.now() - startedAt : 0);
    _set({'status': 'ended', 'reason': reason});
    if (identical(_cur, c)) _cur = null;
    Timer(Duration(milliseconds: _t['hold']!), () {
      final cur = state.call;
      if (cur != null && cur.status == 'ended' && cur.id == c.idB64) {
        state.call = null;
      }
    });
  }

  Future<void> _begin(_Call c) async {
    _stopAlert(c, 'answered');
    c.ringTimer?.cancel();
    _set({'status': 'connecting'});
    try {
      await ensureMic();
      if (c.done) return;
      c.audio = await newAudio();
      if (c.done) {
        c.audio!.stop();
        return;
      }
      final audio = c.audio!;
      if (audio is OpusCallAudio) {
        audio.onSystemEnd = () {
          if (identical(_cur, c) && !c.done) hangup();
        };
      }
      await audio.start((frames) => js.fire(_sendFrames(c, frames)));
    } catch (_) {
      try {
        c.audio?.stop();
      } catch (_) {}
      _finish(c, 'mic', 'end');
      return;
    }
    if (c.done) {
      c.audio!.stop();
      return;
    }
    if (state.call?.muted == true) c.audio!.setMuted(true);
    c.live = true;
    if (c.preferRelayUntil > 0) c.preferRelayUntil = js.now() + 6000;
    if (c.videoCapable) {
      c.video = CallVideo(
        camera!,
        _set,
        (image, token) => _sendVideo(c, image, token),
        () => _quality(c).level,
        hd: c.hd,
        speed: () => path?.call(c.peer, c.node)?.kbps ?? 0,
        internet: () => _internetPath(c),
        rttMs: () => path?.call(c.peer, c.node)?.rttMs ?? 0,
      );
    }
    c.lastRx = js.now();
    c.liveAt = js.now();
    _set({
      'status': 'active',
      'startedAt': js.now(),
      'videoCapable': c.videoCapable,
    });
    _adapt(c);
    c.watch = Timer.periodic(const Duration(seconds: 1), (_) => _tick(c));
  }

  Future<void> _sendFrames(_Call c, List<Uint8List> frames) async {
    if (!identical(_cur, c) || c.done || !c.live) return;
    if (!hasNeighbor(c.peer, c.node)) return;
    final generation = c.muteGeneration;
    final packet = await sealFrame(
      c.key!,
      c.id,
      c.role,
      c.seq++,
      packFrames(frames),
    );
    if (c.live && generation == c.muteGeneration) {
      sendMedia(c.peer, packet, c.node);
    }
  }

  Future<bool> _sendVideo(_Call c, Uint8List image, int token) async {
    if (!c.live || !c.videoCapable) return false;
    // Keep AES-GCM nonce spaces separate: audio 0/1, video 2/3.
    final sealed = await sealFrame(
      c.key!,
      c.id,
      2 + c.role,
      c.videoSeq++,
      image,
    );
    if (!c.live || c.video?.generation != token || _quality(c).level == 0) {
      return false;
    }
    final packet = concat([
      Uint8List.fromList([videoTag]),
      sealed,
    ]);
    final sender = sendVideo;
    if (sender != null) return sender(c.peer, packet, c.node);
    return sendMedia(c.peer, packet, c.node);
  }

  ({int bitrate, int level}) _quality(_Call c) {
    final q = callQuality(
      path?.call(c.peer, c.node),
      c.reconnecting || c.slowTicks > 0 || !hasNeighbor(c.peer, c.node),
    );
    if (!c.hd && q.level == 3) return (bitrate: q.bitrate, level: 2);
    return q;
  }

  void _adapt(_Call c) {
    final q = _quality(c);
    // Step down immediately. Wait for three healthy samples before stepping up.
    final improving =
        q.bitrate > c.bitrate || (c.video != null && q.level > c.video!.level);
    if (c.bitrate != 0 && improving && ++c.stable < 3) {
      final video = c.video;
      if (video != null) video.tick(video.level);
      _set({'internetPath': _internetPath(c)});
      return;
    }
    c.stable = 0;
    c.bitrate = q.bitrate;
    final audio = c.audio;
    if (audio is AdaptiveAudio) (audio as AdaptiveAudio).setBitrate(q.bitrate);
    c.video?.tick(q.level);
    _set({
      'audioRate': q.bitrate,
      'videoLevel': q.level,
      'internetPath': _internetPath(c),
      if (q.level > 0 && state.call?['videoProblem'] == 'callVideoNetwork')
        'videoProblem': null,
    });
  }

  void _tick(_Call c) {
    if (!c.live) return;
    final now = js.now();
    // Android may leave a stale LAN neighbor visible for a few seconds.
    if (now - c.lastRx >= 2000 && now >= c.preferRelayUntil) {
      if (_internetPath(c) != null) onStall?.call(c.peer);
      c.preferRelayUntil = now + 6000;
    }
    final present = hasNeighbor(c.peer, c.node);
    if (!present && c.goneAt == 0) c.goneAt = now;
    if (now - c.lastRx >= (c.heard ? _t['silence']! : _t['first']!) ||
        c.goneAt != 0 && now - c.goneAt >= _t['gone']!) {
      _finish(c, 'lost', 'end');
      return;
    }
    if (!present || c.heard && now - c.lastRx >= 2000) {
      c.reconnecting = true;
    }
    if (c.lost >= 2 && c.lost * 10 >= c.received + c.lost) {
      c.slowTicks = 3;
    } else if (c.slowTicks > 0) {
      c.slowTicks--;
    }
    c.lost = c.received = 0;
    _adapt(c);
    if (c.reconnecting) {
      c.micQuiet = c.outQuiet = 0;
      _set({'reconnecting': true, 'warn': ''});
      return;
    }
    final audio = c.audio!;
    final st = audio.stats();
    final mic = (st['mic'] as num?) ?? 0;
    final out = (st['out'] as num?) ?? 0;
    final recv = (st['recv'] as num?)?.toInt() ?? 0;
    final warnAfter = _t['warn']!;
    c.micQuiet = state.call?.muted != true && mic < _quiet ? c.micQuiet + 1 : 0;
    if (c.micQuiet >= warnAfter && !c.fellBack) {
      c.fellBack = true;
      c.micQuiet = 0;
      js.fire(audio.fallback());
    }
    c.outQuiet = recv > c.lastRecv && out < _quiet ? c.outQuiet + 1 : 0;
    c.lastRecv = recv;
    final warn = c.micQuiet >= warnAfter
        ? 'mic'
        : c.outQuiet >= warnAfter
        ? 'out'
        : !c.heard && js.now() - c.liveAt > warnAfter * 1000
        ? 'none'
        : '';
    final link = path?.call(c.peer, c.node);
    _set({
      'stats': st,
      'warn': warn,
      'relayRttMs': isInternetCall(link) && link!.rttMs > 0 ? link.rttMs : null,
    });
  }

  Future<void> start(String peer) async {
    if (_cur != null) throw RipploError('call_busy');
    if (!supported()) throw RipploError('call_unsupported');
    try {
      await ensureMic();
    } catch (_) {
      throw RipploError('call_mic');
    }
    if (_cur != null) throw RipploError('call_busy');
    if (!hasNeighbor(peer, null)) throw RipploError('call_no_link');
    final raw = random(_keyLen);
    final c = _Call(peer, 0, random(_idLen));
    _cur = c;
    state.call = {
      'peer': peer,
      'dir': 'out',
      'status': 'ringing',
      'internetPath': _internetPath(c),
      'muted': false,
      'startedAt': 0,
      'id': c.idB64,
    };
    c.key = importCallKey(raw);
    if (c.done) return;
    c.ringTimer = Timer(
      Duration(milliseconds: _t['ring']!),
      () => _finish(c, 'noanswer', 'end'),
    );
    js.fire(
      signal(peer, {
        't': 'call',
        'k': 'offer',
        if (camera != null) 'video': 1,
        if (camera != null) 'hd': 1,
        'id': c.idB64,
        'key': b64(raw),
        'ts': js.now(),
      }).then<void>((ok) {
        if (!ok && !c.done && _ringing) _finish(c, 'unreachable', null);
      }),
    );
  }

  Future<void> _onOffer(
    String f,
    Map<String, Object?> msg,
    bool viaRelay,
  ) async {
    final id = _decode(msg['id'], _idLen);
    final raw = _decode(msg['key'], _keyLen);
    if (id == null || raw == null) return;
    final ts = msg['ts'];
    if (js.isFiniteNum(ts) && js.now() - (ts as num) > _t['stale']!) return;
    final cur = _cur;
    if (cur != null && msg['id'] == cur.idB64) return;
    final now = js.now();
    _recentOffers.removeWhere((_, at) => now - at > _t['stale']!);
    final token = '$f.${b64(id)}';
    if (_recentOffers.containsKey(token)) return;
    if (_recentOffers.length >= 128) {
      _recentOffers.remove(_recentOffers.keys.first);
    }
    _recentOffers[token] = now;
    if (cur != null || !supported()) {
      js.fire(
        signal(f, {'t': 'call', 'k': 'decline', 'id': msg['id'], 'r': 'busy'}),
      );
      return;
    }
    final c = _Call(f, 1, id);
    if (viaRelay) c.preferRelayUntil = js.now() + 60000;
    c.videoCapable = camera != null && msg['video'] == 1;
    c.hd = c.videoCapable && msg['hd'] == 1;
    _cur = c;
    state.call = {
      'peer': f,
      'dir': 'in',
      if (viaRelay) 'relayOffer': true,
      'status': 'ringing',
      'internetPath': _internetPath(c),
      'muted': false,
      'startedAt': 0,
      'id': c.idB64,
    };
    c.key = importCallKey(raw);
    if (viaRelay && relayAlert != null) {
      c.relayRinging = true;
      relayAlert!(f, c.idB64, 'ringing');
    } else {
      notify(f);
    }
    c.ringTimer = Timer(
      Duration(milliseconds: _t['ring']!),
      () => _finish(c, 'missed', null),
    );
  }

  Future<void> onSignal(
    String f,
    Map<String, Object?> msg, {
    bool viaRelay = false,
  }) async {
    final k = msg['k'];
    if (k == 'offer') return _onOffer(f, msg, viaRelay);
    final c = _cur;
    if (c == null || c.peer != f || msg['id'] != c.idB64) return;
    if (k == 'accept' && c.role == 0 && _ringing) {
      if (viaRelay) c.preferRelayUntil = js.now() + 6000;
      c.videoCapable = camera != null && msg['video'] == 1;
      c.hd = c.videoCapable && msg['hd'] == 1;
      await _begin(c);
    } else if (k == 'decline') {
      _finish(c, msg['r'] == 'busy' ? 'busy' : 'declined', null);
    } else if (k == 'end') {
      _finish(c, c.role == 1 && _ringing ? 'missed' : 'ended', null);
    }
  }

  Future<void> accept() async {
    final c = _cur;
    if (c == null || c.role != 1 || !_ringing) return;
    c.ringTimer?.cancel();
    js.fire(
      signal(c.peer, {
        't': 'call',
        'k': 'accept',
        'id': c.idB64,
        if (c.videoCapable) 'video': 1,
        if (c.hd) 'hd': 1,
      }),
    );
    await _begin(c);
  }

  void hangup() {
    final c = _cur;
    if (c == null) return;
    final ringing = _ringing;
    if (c.role == 1 && ringing) {
      _finish(c, 'declined', 'decline');
    } else {
      _finish(c, ringing ? 'cancelled' : 'ended', 'end');
    }
  }

  Future<void> onMedia(
    Uint8List bytes,
    String? node, {
    String? relayPeer,
    bool Function()? active,
  }) async {
    final c = _cur;
    if (c == null || !c.live || (relayPeer != null && relayPeer != c.peer)) {
      return;
    }
    if (bytes.isNotEmpty && bytes.first == videoTag) {
      if (!c.videoCapable || bytes.length > 60030) return;
      try {
        final image = await openFrame(
          c.key!,
          c.id,
          3 - c.role,
          Uint8List.sublistView(bytes, 1),
        );
        if (c.live && active?.call() != false) {
          c.video?.receive(image.seq, image.plain);
        }
      } catch (_) {}
      return;
    }
    ({int seq, Uint8List plain}) opened;
    try {
      opened = await openFrame(c.key!, c.id, 1 - c.role, bytes);
    } catch (_) {
      return;
    }
    if (!identical(_cur, c) ||
        active?.call() == false ||
        opened.seq <= c.lastSeq) {
      return;
    }
    List<Uint8List> frames;
    try {
      frames = unpackFrames(opened.plain);
    } catch (_) {
      return;
    }
    final now = js.now();
    if (c.heard) {
      final missing = opened.seq - c.lastSeq - 1;
      c.lost += missing;
      final Object? audio = c.audio;
      if (relayPeer != null &&
          missing == 1 &&
          !c.reconnecting &&
          now - c.lastRx >= 0 &&
          now - c.lastRx <= 250 &&
          frames.length == callBatch &&
          audio is LossConcealment) {
        audio.concealBatch();
      }
    }
    c.lastRx = now;
    c.received++;
    c.lastSeq = opened.seq;
    c.heard = true;
    c.goneAt = 0;
    if (c.reconnecting) {
      c.reconnecting = false;
      _set({'reconnecting': false});
    }
    if (node != null && node.isNotEmpty) c.node = node;
    c.audio!.play(frames);
  }

  void setMuted(bool muted) {
    final c = _cur;
    if (c == null) return;
    c.muteGeneration++;
    c.audio?.setMuted(muted);
    _set({'muted': muted});
  }
}
