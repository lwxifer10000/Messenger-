import 'dart:async';
import 'dart:math' show min, max;
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/foundation.dart' show Listenable, mapEquals;
import 'package:cryptography/cryptography.dart';

import '../crypto/call_frame_encryption.dart';
import '../simplex/overlay_call_negotiation.dart';
import '../simplex/overlay_media_link.dart';
import '../crypto/contact_card_codec.dart';
import '../util/byte_encoding.dart';
import '../util/js_compat.dart' as js;
import 'call_audio_engine.dart';
import 'call_diagnostics.dart';
import 'app_state.dart';
import 'call_video.dart';
import 'onion_video_codec.dart';
import 'direct_call.dart';

const _defaultTiming = <String, int>{
  'ring': 45000,
  'silence': 15000,
  'recovery': 30000,
  'first': 30000,
  'hold': 2500,
  'stale': 120000,
  'warn': 4,
  'gone': 15000,
};
const _quiet = 0.003;
/// Voice quality increases only after the measured private path is healthy.
int onionVoiceBitrate({required bool weak, required bool heard,
    required int rttMs, required int? jitterMs}) {
  if (weak) return 12000;
  if (!heard || rttMs <= 0 || jitterMs == null) return 16000;
  if (rttMs <= 250 && jitterMs <= 35) return 24000;
  if (rttMs <= 450 && jitterMs <= 65) return 20000;
  return 16000;
}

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

/// Keep the same Android audio session throughout discovery and selection.
/// A late result must never switch the output of a replacement call.
class CallAudioOutputs {
  CallAudioOutputs(String? Function() session, this._refresh, {this.outputChanges})
      : _current = session, _session = session();

  static const _channel = MethodChannel('ripplo/audio');
  final Listenable? outputChanges;
  final String? Function() _current;
  final Future<void> Function() _refresh;
  final String? _session;
  bool get current => _session != null && _current() == _session;

  Future<List<({int id, String kind, bool active})>> devices() async {
    if (!current) return [];
    try {
      final rows = await _channel
          .invokeListMethod<dynamic>('audioOutputs', {'session': _session})
          .timeout(const Duration(seconds: 2));
      if (rows == null || !current) return [];
      return [
        for (final row in rows)
          (id: row['id'] as int, kind: row['kind'] as String, active: row['active'] == true),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<bool> select(int device) async {
    if (!current) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
          'audioSelect', {'session': _session, 'id': device}).timeout(const Duration(seconds: 3));
      if (ok != true || !current) return false;
      await _refresh();
      return current;
    } catch (_) {
      return false;
    }
  }
}

/// Smoothed arrival variation for consecutive, authenticated Opus batches.
/// No sender timestamp is available, so compare spacing to encoded duration.
class VoiceTiming {
  int _samples = 0;
  double _variation = 0;

  void reset() {
    _samples = 0;
    _variation = 0;
  }

  void observe(int elapsedMs, int frames) {
    if (elapsedMs <= 0 || elapsedMs > 250 ||
        (frames != callBatch && frames != fastCallBatch)) {
      reset();
      return;
    }
    final expected = frames * callFrame * 1000 ~/ callRate;
    final delta = (elapsedMs - expected).abs();
    _variation += (delta - _variation) / (_samples == 0 ? 1 : 8);
    if (_samples < 8) _samples++;
  }

  int? get jitterMs => _samples < 4 ? null : _variation.round();

  // Shorten the hold only after a stable streak. Keep the 18 ms budget
  // on variable links and during initial setup or handover.
  int get reorderMs => _samples < 8 ? 18 : min(18, 8 + 2 * _variation.round());
  int get videoLimit => _samples < 8 || _variation < 16 ? 3 :
      (_variation < 32 ? 2 : 1);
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
  bool progress = false, presented = false, reported = false;
  Timer? retryOffer;
  Timer? progressRetry;
  bool alertBlocked = false;
  int lastSeq = -1;
  final timing = VoiceTiming();
  final diagnostics = CallDiagnostics();
  int reordered = 0;
  int missed = 0;
  Timer? reorderTimer;
  ({int seq, bool Function()? active, void Function() play})? pendingVoice;

  void discardPending() {
    reorderTimer?.cancel();
    reorderTimer = null;
    pendingVoice = null;
  }

  int videoSeq = 0;
  bool videoCapable = false;
  bool hadVideo = false;
  bool hd = false;
  bool directCapable = false;
  bool movingMedia = false;
  bool reopenVideo = false;
  bool scopedAck = false;
  bool scopedControl = false;
  bool scopedStart = false;
  final starts = DirectStarts();
  int mediaAttempt = 0;
  final retiredOffers = <int>{};
  DirectCall? media;
  bool get nativeMedia => media?.connected == true && !media!.closed;
  CallVideo? video;
  bool reconnecting = false;
  int lost = 0;
  int received = 0;
  int slowTicks = 0;
  int severeLoss = 0;
  int stable = 0;
  int bitrate = 0;
  int muteGeneration = 0;
  int lastRx = 0, nextRouteCheck = 0, routeRequest = 0;
  int? mediaDisconnectedAt, lastStallRepair;
  int liveAt = 0;
  Timer? ringTimer;
  int ringUntil = 0;
  int answerUntil = 0;
  Timer? watch;
  int outQuiet = 0;
  int lastRecv = 0;
  bool fellBack = false;
  bool recoveringMic = false;
  int lastFrames = 0;
  int stalledTicks = 0;
  int zeroTicks = 0;
  bool relayRinging = false;
  bool wifiHandover = false;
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
    this.checkVideoPath,
    this.relayAlert,
    this.elapsedMs,
    this.beforeMedia,
    this.reserveHeight,
    this.reserveCodecMask,
    this.reserveCodecWaiting,
    this.reserveCodecFeedback,
    this.reserveVideoExhausted,
    this.videoRtt,
    this.previewOnly,
    this.reserveSlotChanged,
    this.reserveDiagnostics,
    this.recoverRtc,
    this.canRepairMedia,
    this.allowWifiHandover,
    this.onFinished,
    this.path,
    this.network,
    this.directConfig,
    Map<String, int> timing = const {},
  }) : _t = {..._defaultTiming, ...timing};

  final int Function()? reserveHeight, videoRtt, reserveCodecMask;
  final bool Function()? reserveCodecWaiting, reserveCodecFeedback;
  final bool Function()? reserveVideoExhausted;
  final bool Function()? previewOnly;
  final Future<void> Function(int)? reserveSlotChanged;
  final Map<String, int> Function()? reserveDiagnostics;
  final String Function()? network;
  final DirectConfig? Function(String peer, String? node)? directConfig;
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

  /// Keep key ownership inside the accepted call owner; no raw call key is
  /// exported to routing, the platform bridge, or the signaling envelope.
  Future<bool> openPrivateMedia(String peer, String id, OverlayCallNegotiation candidate, {
    required void Function(OverlayMediaPacketKind, Uint8List) packet,
    required void Function(bool) changed,
  }) async {
    final c = _cur;
    if (c == null || c.peer != peer || c.idB64 != id || !c.live || c.done ||
        c.key == null || state.call?.status != 'active') { return false; }
    bool current() => identical(c, _cur) && c.live && !c.done &&
        state.call?.id == id && state.call?.status == 'active';
    return candidate.startMedia(callKey: c.key!, callId: c.id, role: c.role,
        liveCall: current, packet: packet, changed: changed);
  }
  // Read only synchronously from log(), before this call is retired.
  Map<String, int>? get finishedQuality {
    final c = _cur;
    return c != null && c.done ? c.diagnostics.snapshot() : null;
  }

  Object? _micRequest;
  final Future<bool> Function(String peer, String id)? beforeMedia;
  final void Function(String peer, String id)? onFinished;
  final bool Function(String peer, String id, int silenceMs)? recoverRtc;
  final bool Function(String peer)? canRepairMedia;

  final bool Function(String peer)? allowWifiHandover;

  bool _offerHandover(String peer) =>
      allowWifiHandover?.call(peer) == true &&
      const {
        'lan',
        'wifi-direct',
        'wifi-aware',
        'ble',
        'l2cap',
      }.contains(path?.call(peer, null)?.medium);

  // The local invitation and its acceptance must both carry the capability.
  // Never infer permission from a contact setting changed during a call.
  int? wifiRole(String peer, String id) {
    final c = _cur;
    if (c == null ||
        !c.live ||
        c.done ||
        c.peer != peer ||
        c.idB64 != id ||
        !c.wifiHandover ||
        allowWifiHandover?.call(peer) != true) {
      return null;
    }
    return c.role;
  }

  // A data-channel failure alone is not evidence that the separate
  // native media peer connection has failed. Keep its camera and audio
  // until WebRTC reports a loss or authenticated pulses time out.
  void repairingControl(String peer, String id) {
    final c = _cur;
    if (c == null || !c.live || c.done || c.peer != peer || c.idB64 != id) {
      return;
    }
    if (c.nativeMedia && c.mediaDisconnectedAt == null) return;
    reconnectingRtc(peer, id);
  }

  void reconnectingRtc(String peer, String id) {
    final c = _cur;
    if (c == null || !c.live || c.peer != peer || c.idB64 != id) return;
    c.discardPending();
    c.timing.reset();
    _moveMedia(c);
    c.reconnecting = true;
    c.video?.suspendForHandover();
    _set({'reconnecting': true, 'repairRtc': true, 'warn': ''});
  }

  // Retire the Android transport without sending an end-of-video signal
  // into its replacement. Keep the same UI controller, keys and counters.
  void _moveMedia(_Call c) {
    final old = c.media;
    if (old == null || c.movingMedia) return;
    final id = old.offerId;
    if (id != null && c.retiredOffers.length < 128) c.retiredOffers.add(id);
    old.close();
    c.mediaDisconnectedAt = null;
    c.movingMedia = true;
    c.media = null;
    c.video?.detachTransport();
    _set({
      'directRtc': false,
      'stats': null,
      'mediaRoute': null,
      'viaTurn': null,
      'uploadLimited': false,
      'videoStats': null,
      'videoProblem': null,
    });
  }

  void transportReady(String peer, String id) {
    final c = _cur;
    if (c == null || !c.live || c.done || c.peer != peer || c.idB64 != id) {
      return;
    }
    if (c.movingMedia && directConfig?.call(c.peer, c.node) != null) {
      _prepareVideo(c, retry: true);
    }
  }

  void transportFailed(String peer, String id) {
    final c = _cur;
    if (c != null && c.peer == peer && c.idB64 == id && !c.done) {
      _finish(c, 'lost', 'end');
    }
  }

  final CallCamera? camera;
  final void Function(String peer, String id, String phase, int remaining)?
  relayAlert;
  final int Function()? elapsedMs;
  final _clock = Stopwatch()..start();
  int get _elapsed => elapsedMs?.call() ?? _clock.elapsedMilliseconds;
  int get ringRemaining => max(0, (_cur?.ringUntil ?? 0) - _elapsed);

  // Acknowledge the user's action without granting media access. Only the
  // authenticated accept payload may advance negotiation to _begin.
  void remoteAnswering(String peer, String id) {
    final c = _cur;
    if (c == null || c.role != 0 || c.done || c.peer != peer ||
        c.idB64 != id || !_ringing || c.answerUntil != 0 ||
        ringRemaining == 0 || state.call?['simplexCall'] != true) {
      return;
    }
    c.reported = true;
    c.retryOffer?.cancel();
    c.ringTimer?.cancel();
    // Never shorten the original offer window. Duplicate receipts cannot
    // restart or lengthen this one-shot setup deadline.
    c.answerUntil = max(c.ringUntil, _elapsed + _t['first']!);
    c.ringTimer = Timer(Duration(milliseconds: max(0, c.answerUntil - _elapsed)), () {
      if (identical(c, _cur) && !c.done && _ringing) {
        _finish(c, 'unreachable', 'end');
      }
    });
    lastStage = 'negotiating';
    _set({'remoteAnswer216': true, 'remoteReceived': true, 'remoteBlocked': false});
  }

  void _stopAlert(_Call c, String phase) {
    if (!c.relayRinging) return;
    c.relayRinging = false;
    relayAlert?.call(c.peer, c.idB64, phase, 0);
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
  final void Function(String peer, String? node)? checkVideoPath;
  CallVideo? get video => _cur?.video;
  final _recentOffers = <String, int>{};
  bool _rememberOffer(String peer, Uint8List id) {
    final now = _elapsed;
    _recentOffers.removeWhere((_, at) => now - at > _t['stale']!);
    final token = '$peer.${b64(id)}';
    if (_recentOffers.containsKey(token)) return false;
    if (_recentOffers.length >= 128) {
      _recentOffers.remove(_recentOffers.keys.first);
    }
    _recentOffers[token] = now;
    return true;
  }

  bool prefersRelay(String id) {
    final c = _cur;
    return c != null && c.peer == id && _elapsed < c.preferRelayUntil;
  }

  String? _internetPath(_Call c) {
    final link = path?.call(c.peer, c.node);
    return isInternetCall(link) ? link!.medium : null;
  }

  static Future<void> _noMic() async {}

  void _set(Map<String, Object?> patch) {
    final c = _cur;
    if (c != null && c.live && !c.done) c.diagnostics.update(patch);
    final current = state.call;
    if (current != null &&
        patch.entries.every(
          (e) => current.containsKey(e.key) && current[e.key] == e.value,
        )) {
      return;
    }
    state.call = {...?current, ...patch};
  }

  String lastStage = 'idle';
  int retries = 0;
  bool get _ringing => state.call?.status == 'ringing';

  Future<void> _callCue(_Call c, {required bool connected}) async {
    final audio = c.audio;
    if (audio is! OpusCallAudio) return;
    final token = audio.activeVoiceToken;
    if (token == null) return;
    try {
      await const MethodChannel('ripplo/audio').invokeMethod<void>('callCue', {
        'session': token,
        'connected': connected,
      });
    } catch (_) {
      // Feedback is optional and cannot delay signaling.
    }
  }

  void _finish(_Call c, String reason, String? tell, {bool timeout = false}) {
    if (c.done) return;
    c.diagnostics.route(state.call?['reserveRoute']);
    c.diagnostics.finish(reason, lastStage, peer: tell == null, timeout: timeout);
    c.done = true;
    c.retryOffer?.cancel();
    c.progressRetry?.cancel();
    if (reason == 'mic') lastStage = 'microphone';
    if (reason == 'lost') lastStage = 'lost';
    if (reason == 'declined' || reason == 'busy') lastStage = reason;
    _stopAlert(c, reason == 'missed' ? 'missed' : 'closed');
    if (c.live) unawaited(_callCue(c, connected: false));
    c.live = false;
    c.discardPending();
    c.video?.close();
    c.media?.close();
    c.ringTimer?.cancel();
    c.watch?.cancel();
    if (tell != null) {
      js.fire(
        signal(c.peer, {
          't': 'call',
          'k': tell,
          'id': c.idB64,
          if (tell == 'end' &&
              state.call?['simplexCall'] == true &&
              (reason == 'lost' || reason == 'unreachable'))
            'r': 'transport',
        }),
      );
    }
    onFinished?.call(c.peer, c.idB64);
    try {
      c.audio?.stop();
    } catch (_) {
      // A detached audio backend must not leave the UI in an active call.
      lastStage = 'microphone';
    }
    final startedAt = state.call?.startedAt ?? 0;
    _set({'usedVideo': c.hadVideo || c.video?.usedVideo == true});
    log(c.peer, reason, startedAt != 0 ? max(0, _elapsed - c.liveAt) : 0);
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
    c.retryOffer?.cancel();
    c.progressRetry?.cancel();
    lastStage = 'negotiating';
    _stopAlert(c, 'answered');
    c.ringTimer?.cancel();
    _set({'status': 'connecting'});
    if (beforeMedia != null) {
      bool ready;
      try {
        // Longer than the full direct + onion negotiation budget (78 s).
        ready = await beforeMedia!(c.peer, c.idB64)
            .timeout(const Duration(seconds: 90));
      } catch (_) {
        if (!c.done) _finish(c, 'unreachable', 'end');
        return;
      }
      if (c.done) return;
      if (!ready) {
        _finish(c, 'unreachable', 'end');
        return;
      }
    }
    try {
      await ensureMic().timeout(const Duration(seconds: 45));
      if (c.done) return;
      // The factory can finish after hangup or timeout. Retire that specific
      // instance without ever publishing it as the next call's audio.
      c.audio = await newAudio().then((audio) {
        if (c.done) audio.stop();
        return audio;
      }).timeout(const Duration(seconds: 12));
      if (c.done) return;
      final audio = c.audio!;
      if (audio is OpusCallAudio) {
        audio.onRouteChanged = () {
          if (identical(_cur, c) && c.live) {
            c.nextRouteCheck = _elapsed + 1500;
            js.fire(speaker());
          }
        };
        audio.onSystemEnd = () {
          if (identical(_cur, c) && !c.done) hangup();
        };
      }
      await audio.start((frames) => js.fire(_sendFrames(c, frames)))
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      _finish(c, 'mic', 'end');
      return;
    }
    if (c.done) {
      c.audio!.stop();
      return;
    }
    if (state.call?.muted == true) c.audio!.setMuted(true);
    lastStage = 'media';
    c.live = true;
    if (c.role == 1) unawaited(_callCue(c, connected: true));
    if (c.preferRelayUntil > 0) c.preferRelayUntil = _elapsed + 6000;
    final route = state.call?['reserveRoute'];
    c.diagnostics.route(route);
    if (route != null || state.call?['frameTransport'] == true) {
      c.directCapable = false;
    }
    if (state.call?['frameTransport'] == true) {
      c.reopenVideo = false;
      c.videoCapable = camera is FrameCamera || camera is AndroidCallCamera;
      c.hd = c.videoCapable;
    } else if (route == 'Tor · Onion Audio') {
      c.videoCapable = false;
      _set({'startCamera': false, 'videoRequested': false});
    }
    _prepareVideo(c);
    c.lastRx = _elapsed;
    c.liveAt = _elapsed;
    _set({
      'status': 'active',
      'startedAt': js.now(),
      'videoCapable': c.videoCapable,
      if (c.wifiHandover) 'wifiHandover': true,
    });
    _adapt(c);
    if (c.media != null && !c.media!.localOnDemand) unawaited(c.media!.start());
    // Only the initiator's explicit gesture can request local capture.
    // Consume it once, never on a media restart or a remote offer.
    if (c.role == 0 && state.call?['startCamera'] == true) {
      _set({'startCamera': false});
      if (!state.lockedCall && c.video != null) {
        c.video!.toggle();
      } else {
        _set({'videoProblem': 'callVideoNetwork'});
      }
    }
    js.fire(speaker());
    c.watch = Timer.periodic(const Duration(seconds: 1), (_) => _tick(c));
  }

  // The call owns the encryption counters. A new WebRTC attempt only
  // replaces the bridge token and its native surfaces.
  void _prepareVideo(_Call c, {bool retry = false}) {
    if (c.directCapable) {
      final config = directConfig?.call(c.peer, c.node);
      if (config != null) {
        c.media = DirectCall(
          config: config,
          localOnDemand:
              retry ||
              config.lan &&
                  (c.reopenVideo ||
                      path?.call(c.peer, c.node)?.medium == 'wifi-aware'),
          retiredOffers: c.retiredOffers,
          scopedAck: c.scopedAck,
          scopedControl: c.scopedControl,
          starts: c.scopedStart ? c.starts : null,
          canResume: () =>
              identical(_cur, c) &&
              c.live &&
              !c.done &&
              (wifiRole(c.peer, c.idB64) != null ||
                  state.call?['simplexCall'] == true),
          token: retry ? '${c.idB64}.${++c.mediaAttempt}' : c.idB64,
          caller: c.role == 0,
          send: (packet) => _sendVideo(c, packet, c.video?.generation ?? 0),
          event: (name, value) => _directEvent(c, name, value),
        );
      }
      if (c.movingMedia && c.media != null && c.video != null) {
        c.movingMedia = false;
        c.video!.attachTransport(c.media!);
        _set({'videoCapable': true, 'videoProblem': null});
        return;
      }
      c.videoCapable = c.media != null;
    }
    if (c.videoCapable) {
      final adaptive = state.call?['frameTransport'] == true;
      int height() => reserveHeight?.call() ?? 240;
      c.video = CallVideo(
        adaptive && camera is AndroidCallCamera
            ? ReserveCamera(camera!, height, constrained: true) : camera!,
        _set,
        (image, token) => _sendVideo(c, image, token),
        () => _quality(c).level,
        reserveHeight: adaptive ? height : null,
        reserveCodecMask: adaptive ? reserveCodecMask : null,
        reserveCodecWaiting: adaptive ? reserveCodecWaiting : null,
        reserveCodecFeedback: adaptive ? reserveCodecFeedback : null,
        reserveVideoExhausted: adaptive ? reserveVideoExhausted : null,
        videoRtt: adaptive ? videoRtt : null,
        previewOnly: adaptive ? previewOnly : null,
        reserveSlotChanged: adaptive ? reserveSlotChanged : null,
        reserveDiagnostics: adaptive ? reserveDiagnostics : null,
        hd: c.media != null || c.hd,
        media: c.media,
        checkPath: checkVideoPath == null
            ? null
            : () {
                if (c.live && identical(_cur, c)) {
                  checkVideoPath!(c.peer, c.node);
                }
              },
        medium: () {
          final link = path?.call(c.peer, c.node);
          return isInternetCall(link)
              ? network?.call() ?? link!.medium
              : link?.medium ?? '';
        },
        waitForHandover: () {
          if (!c.live) return false;
          final online = state.call?['simplexCall'] == true;
          if (online && c.reconnecting) return true;
          return !hasNeighbor(c.peer, c.node) &&
              (online || wifiRole(c.peer, c.idB64) != null);
        },
        speed: () => path?.call(c.peer, c.node)?.kbps ?? 0,
        internet: () => _internetPath(c),
        rttMs: () => path?.call(c.peer, c.node)?.rttMs ?? 0,
      );
    }
  }

  void _directEvent(_Call c, String name, Object? data) {
    if (!identical(c, _cur) || !c.live || c.done) return;
    switch (name) {
      case 'connected':
        c.mediaDisconnectedAt = null;
        c.lastRx = _elapsed;
        c.goneAt = 0;
        c.reconnecting = false;
        c.discardPending();
        c.timing.reset();
        c.video?.directConnected();
        _set({
          'directRtc': true,
          'repairRtc': false,
          'warn': '',
          'reconnecting': false,
          'stats': null,
        });
      case 'frame':
        if (data is Map) c.video?.directFrame(data);
      case 'mediaRoute':
        if (state.call?['mediaRoute'] != data) _set({'mediaRoute': data});
      case 'viaTurn':
        if (state.call?['viaTurn'] != data) _set({'viaTurn': data});
      case 'voiceStats':
        if (!c.nativeMedia || c.mediaDisconnectedAt != null || data is! Map) return;
        final sample = <String, int>{};
        for (final name in const ['roundTripMs', 'voiceJitterMs', 'lossPercent']) {
          final value = data[name];
          if (value is int && value >= 0 && value <= (name == 'lossPercent' ? 100 : 30000)) {
            sample[name] = value;
          }
        }
        // Even identical reports are distinct samples for the average.
        c.diagnostics.voice(
          rtt: sample['roundTripMs'],
          jitter: sample['voiceJitterMs'],
          loss: sample['lossPercent'],
        );
        if (!mapEquals(state.call?.stats, sample)) {
          _set({'stats': sample});
        }
      case 'videoStats':
        final previous = state.call?['videoStats'];
        if (data is Map &&
            state.call?['cameraOn'] == true &&
            !(previous is Map && mapEquals(previous, data))) {
          _set({'videoStats': data});
        }
      case 'uploadLimited':
        _set({'uploadLimited': data == true});
      case 'remoteOff':
        c.video?.directRemoteOff();
      case 'cameraError':
        c.video?.stop(problem: 'callHdUnavailable');
      case 'cameraOff':
        c.video?.stop();
      case 'mediaStall':
        if (c.nativeMedia) c.diagnostics.stalled();
        // Preserve the call if the authenticated recovery route is unavailable.
        final now = _elapsed;
        final last = c.lastStallRepair;
        if (data is! int ||
            !c.nativeMedia ||
            c.mediaDisconnectedAt != null ||
            c.reconnecting ||
            c.movingMedia ||
            state.call?['repairRtc'] == true ||
            (last != null && now - last < 30000) ||
            c.media?.canResume?.call() != true ||
            canRepairMedia?.call(c.peer) != true) {
          return;
        }
        if (recoverRtc?.call(c.peer, c.idB64, data) == true) {
          c.lastStallRepair = now;
          reconnectingRtc(c.peer, c.idB64);
        }
      case 'reconnecting':
        final lost = data == true;
        if (lost) {
          c.mediaDisconnectedAt ??= _elapsed;
          c.video?.receivedFps = 0;
        } else {
          c.mediaDisconnectedAt = null;
        }
        _set({'reconnecting': lost, if (lost) ...{'uploadLimited': false, 'stats': null}});
      case 'failed':
        c.mediaDisconnectedAt = null;
        final old = c.media;
        final wasStarted = old?.started == true;
        final wasConnected = old?.connected == true;
        if (wasConnected && data == 'ice') c.diagnostics.failedIce();
        if (wasConnected &&
            data == 'ice' &&
            (wifiRole(c.peer, c.idB64) != null ||
                state.call?['simplexCall'] == true)) {
          reconnectingRtc(c.peer, c.idB64);
          return;
        }
        final id = old?.offerId;
        if (id != null && c.retiredOffers.length < 128) c.retiredOffers.add(id);
        c.video?.close();
        c.hadVideo |= c.video?.usedVideo == true;
        c.video = null;
        c.media = null;
        c.videoCapable = false;
        // A failed media service must not permanently remove the camera
        // control. Never reopen the camera without a fresh, explicit tap.
        if (c.reopenVideo &&
            wasStarted &&
            identical(c, _cur) &&
            c.live &&
            !c.done) {
          _prepareVideo(c, retry: true);
        }
        c.lastFrames = -1;
        c.stalledTicks = c.zeroTicks = 0;
        _set({
          'directRtc': false,
          'viaTurn': null,
          'mediaRoute': null,
          'videoStats': null,
          'uploadLimited': false,
          'videoCapable': c.videoCapable,
          'cameraPending': false,
          'cameraOn': false,
          'videoProblem': !wasStarted
              ? null
              : c.videoCapable
              ? switch (data) {
                  'gather' => 'rtcGatherFailed',
                  'sdp' => 'rtcSdpFailed',
                  'turn' => 'rtcUnverified',
                  'signal' => 'rtcVideoSignal',
                  'engine' => 'rtcVideoEngine',
                  'ice' => 'rtcVideoIce',
                  'peer' => 'rtcVideoPeer',
                  _ => 'rtcVideoRetry',
                }
              : path?.call(c.peer, c.node)?.medium == 'wifi-aware' &&
                    !wasConnected
              ? 'callAwareUnavailable'
              : 'callDirectUnavailable',
          'reconnecting': false,
        });
    }
  }

  Future<void> _sendFrames(_Call c, List<Uint8List> frames) async {
    if (!identical(_cur, c) || c.done || !c.live || c.nativeMedia) return;
    if (!hasNeighbor(c.peer, c.node)) return;
    final generation = c.muteGeneration;
    final packet = await sealFrame(
      c.key!,
      c.id,
      c.role,
      c.seq++,
      packFrames(frames),
    );
    if (c.live && !c.nativeMedia && generation == c.muteGeneration) {
      sendMedia(c.peer, packet, c.node);
    }
  }

  Future<bool> _sendVideo(_Call c, Uint8List image, int token) async {
    if (!c.live || !c.videoCapable) return false;
    final video = c.video;
    final epoch = video?.streamEpoch;
    final compressed = OnionCodecFrame.parse(image);
    if (image.isNotEmpty && image.first == onionCodecTag &&
        (compressed == null || video?.sendingCodec != compressed.codec ||
            ((reserveCodecMask?.call() ?? 0) & compressed.codec) == 0)) {
      return false;
    }
    final frame = isVideoImage(image) || compressed != null;
    // Keep AES-GCM nonce spaces separate: audio 0/1, video 2/3.
    final sealed = await sealFrame(
      c.key!,
      c.id,
      2 + c.role,
      c.videoSeq++,
      image,
    );
    final control = image.isNotEmpty && image.first == directTag;
    if (!c.live || !identical(_cur, c) ||
        (frame && (video == null || epoch == null ||
            !identical(video, c.video) || !video.canSendFrame(epoch))) ||
        (!control &&
            (c.video?.generation != token || _quality(c).level == 0))) {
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
    if (state.call?['frameTransport'] == true &&
        (state.call?['reserveRoute'] == 'Tor · Onion Audio' ||
         state.call?['reserveRoute'] == 'Tor · Onion Video')) {
      final weak = c.reconnecting || c.slowTicks > 0;
      final height = reserveHeight?.call() ?? 240;
      final level = c.severeLoss >= 2 ? 0 : weak || height <= 240 ? 1 : height <= 480 ? 2 : 3;
      final rtt = path?.call(c.peer, c.node)?.rttMs ?? 0;
      final rate = onionVoiceBitrate(weak: weak, heard: c.heard,
          rttMs: rtt, jitterMs: c.timing.jitterMs);
      return (bitrate: rate, level: min(level, c.timing.videoLimit));
    }
    if (state.call?['reserveRoute'] == 'Tor · Onion Audio') {
      return (bitrate: c.slowTicks > 0 ? 12000 : 16000, level: 0);
    }
    final route = path?.call(c.peer, c.node);
    final interrupted = c.reconnecting || !hasNeighbor(c.peer, c.node);
    if (!interrupted && c.slowTicks > 0 && isInternetCall(route)) {
      return c.severeLoss >= 2 ? (bitrate: 12000, level: 0) : (bitrate: 16000, level: 1);
    }
    final q = callQuality(route, interrupted || c.slowTicks > 0);
    // A small Wi-Fi probe includes the whole RTT. Use recent authenticated
    // audio to allow a paced, low-resolution start even on a marginal sample.
    // Keep audio priority and stop video for sustained heavy loss.
    if (q.level == 0 &&
        !interrupted &&
        route != null &&
        isCallWifi(route.medium) &&
        c.heard &&
        _elapsed - c.lastRx < 1500 &&
        c.severeLoss < 2 &&
        route.kbps >= 180 &&
        route.rttMs < 650) {
      return (bitrate: q.bitrate, level: 1);
    }
    final limit = min(c.hd ? 3 : 2, isInternetCall(route) ? c.timing.videoLimit : 3);
    return (bitrate: q.bitrate, level: min(q.level, limit));
  }

  void _adapt(_Call c) {
    final q = _quality(c);
    final link = path?.call(c.peer, c.node);
    final route = {
      'internetPath': isInternetCall(link) ? link!.medium : null,
      'callMedium': link?.medium,
      if (q.level > 0 && videoRouteErrors.contains(state.call?['videoProblem']) &&
          (state.call?['videoProblem'] != 'callTorVideoLost' ||
              reserveHeight?.call() != 0))
        'videoProblem': null,
    };
    // Step down immediately. Wait for three healthy samples before stepping up.
    final degrading = c.bitrate != 0 && q.bitrate < c.bitrate ||
        (c.video != null && q.level < c.video!.level);
    final improving =
        q.bitrate > c.bitrate || (c.video != null && q.level > c.video!.level);
    if (c.bitrate != 0 && !degrading && improving && ++c.stable < 3) {
      final video = c.video;
      // Start at the lowest video rate while higher rates wait for stability.
      if (video != null) {
        video.tick(
          video.level == 0 && q.level > 0 ? 1 : min(video.level, q.level),
        );
      }
      _set({...route, if (video != null) 'videoLevel': video.level});
      return;
    }
    c.stable = 0;
    c.bitrate = q.bitrate;
    final audio = c.audio;
    if (audio is AdaptiveAudio) (audio as AdaptiveAudio).setBitrate(q.bitrate);
    if (audio is OpusPadding) {
      // Size masking only, not anonymity against timing correlation.
      // Avoid extra padding on slow circuits or during recovery.
      final private = state.call?['frameTransport'] == true &&
          state.call?['reserveRoute'] != null && !c.reconnecting && c.slowTicks == 0;
      (audio as OpusPadding).setPacketPadding(
          private && q.bitrate >= 24000 ? 16 : private && q.bitrate >= 20000 ? 8 : 0);
    }
    c.video?.tick(q.level);
    _set({'audioRate': q.bitrate, 'videoLevel': q.level, ...route});
  }

  String? _outputSession(String id) {
    final c = _cur;
    final audio = c?.audio;
    if (c == null || !c.live || c.done || c.idB64 != id || audio is! OpusCallAudio) return null;
    return audio.activeVoiceToken;
  }

  CallAudioOutputs outputs(String id) {
    final audio = _cur?.audio;
    return CallAudioOutputs(
      () => _outputSession(id),
      () async { await speaker(); },
      outputChanges: audio is OpusCallAudio ? audio.outputChanges : null,
    );
  }

  Future<bool> speaker([bool? on]) async {
    final c = _cur;
    final audio = c?.audio;
    if (c == null || !c.live || audio is! OpusCallAudio) return false;
    final request = ++c.routeRequest;
    try {
      final routed = await audio.speaker(on).timeout(const Duration(seconds: 3));
      if (!identical(c, _cur) || !c.live || request != c.routeRequest || routed == null) {
        return false;
      }
      if (state.call?['speaker'] != routed) _set({'speaker': routed});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _recoverMic(_Call c) async {
    c.recoveringMic = true;
    try {
      await c.audio!.fallback().timeout(const Duration(seconds: 5));
    } catch (_) {
      // A Bluetooth handoff can temporarily remove both input devices.
      if (!identical(_cur, c) || !c.live || c.done) return;
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!identical(_cur, c) || !c.live || c.done) return;
      try {
        await c.audio!.fallback().timeout(const Duration(seconds: 5));
      } catch (_) {
        if (identical(_cur, c) && c.live) _finish(c, 'mic', 'end');
      }
    } finally {
      c.recoveringMic = false;
    }
  }

  // Backstop for devices that miss communication-device callbacks.
  void _checkRoute(_Call c, int now) {
    if (now < c.nextRouteCheck || state.call?['speaker'] == null) return;
    c.nextRouteCheck = now + 15000;
    js.fire(speaker());
  }

  void _tick(_Call c) {
    if (!c.live || c.done || !identical(c, _cur)) return;
    final now = _elapsed;
    c.diagnostics.route(state.call?['reserveRoute']);
    // A LAN neighbor can disappear briefly during network selection. Restore
    // the control when a permitted route returns, without starting capture.
    if (c.reopenVideo &&
        !c.movingMedia &&
        c.media == null &&
        directConfig?.call(c.peer, c.node) != null) {
      _prepareVideo(c, retry: true);
      if (c.videoCapable) _set({'videoCapable': true, 'videoProblem': null});
    }
    // The control channel can still deliver heartbeats while the independent
    // audio/video ICE pair has no usable route. Give ICE a short grace period.
    final stalledAt = c.mediaDisconnectedAt;
    final silence =
        now - (stalledAt == null ? c.lastRx : min<int>(stalledAt, c.lastRx));
    // A native call uses authenticated control pulses, not the fallback
    // audio packets. Its old route can still be listed after Wi-Fi is lost.
    final repairing =
        silence < _t['recovery']! &&
        recoverRtc?.call(c.peer, c.idB64, silence) == true;
    if (repairing && state.call?['repairRtc'] != true) {
      repairingControl(c.peer, c.idB64);
    }
    if (!repairing && c.movingMedia) transportReady(c.peer, c.idB64);
    final media = c.media;
    if (media != null && !media.closed) {
      final config = directConfig?.call(c.peer, c.node);
      if (config == null || config.lan != media.config.lan) {
        if (wifiRole(c.peer, c.idB64) != null ||
            state.call?['simplexCall'] == true) {
          if (c.nativeMedia && c.mediaDisconnectedAt == null) {
            // Keep the bounded pulse watchdog running even while Android
            // has no default route. A stale connection must still expire.
            media.tick();
          } else {
            reconnectingRtc(c.peer, c.idB64);
          }
        } else {
          media.fail();
        }
      } else {
        media.tick();
      }
    }
    if (c.done || !identical(c, _cur)) return;
    if (c.nativeMedia) {
      // A stalled native media route can still receive control pulses.
      // Bound repair by the original disconnect time, just as for Opus.
      if (c.mediaDisconnectedAt != null &&
          now - c.mediaDisconnectedAt! >= _t['recovery']!) {
        _finish(c, 'lost', 'end', timeout: true);
        return;
      }
      c.video?.tick(3);
      _checkRoute(c, now);
      _set({'videoLevel': 3, 'callMedium': path?.call(c.peer, c.node)?.medium});
      return;
    }
    // Android may leave a stale LAN neighbor visible for a few seconds.
    if (!repairing && silence >= 2000 && now >= c.preferRelayUntil) {
      c.preferRelayUntil = now + 6000;
    }
    final present = hasNeighbor(c.peer, c.node);
    if (!present && c.goneAt == 0) c.goneAt = now;
    // A replacement data channel can open before the first authenticated
    // audio frame or native media connection. During that settling period
    // recoverRtc deliberately pauses retries. Keep the original deadline
    // measured from lastRx, even across multiple replacement channels.
    final awaitingMedia = repairing || state.call?['repairRtc'] == true;
    if (silence >=
            (awaitingMedia
                ? _t['recovery']!
                : c.heard
                ? _t['silence']!
                : _t['first']!) ||
        !awaitingMedia && c.goneAt != 0 && now - c.goneAt >= _t['gone']!) {
      _finish(c, 'lost', 'end', timeout: true);
      return;
    }
    if (!present || c.heard && now - c.lastRx >= 2000) {
      c.reconnecting = true;
      c.timing.reset();
      // The stationary peer can detect silence one tick before ICE repair.
      // Pause its existing stream before adaptation drops quality to zero.
      if (state.call?['simplexCall'] == true ||
          wifiRole(c.peer, c.idB64) != null) {
        c.video?.suspendForHandover();
      }
    }
    final samples = c.received + c.lost;
    final loss = samples == 0 || c.nativeMedia || c.reconnecting
        ? null : (100 * c.lost / samples).round().clamp(0, 100);
    if (c.lost >= 2 && c.lost * 10 >= c.received + c.lost) {
      c.slowTicks = 3;
    } else if (c.slowTicks > 0) {
      c.slowTicks--;
    }
    c.severeLoss = c.lost >= 2 && c.lost * 10 >= 3 * (c.received + c.lost)
        ? c.severeLoss + 1
        : 0;
    c.lost = c.received = 0;
    _adapt(c);
    // Check capture independently of the remote stream. Both peers may
    // stop producing frames, even while the LAN still works.
    _checkRoute(c, now);
    final st = c.audio!.stats();
    final mic = (st['mic'] as num?) ?? 0;
    final out = (st['out'] as num?) ?? 0;
    final recv = (st['recv'] as num?)?.toInt() ?? 0;
    final frames = st['frames'];
    final muted = state.call?.muted == true;
    final warnAfter = _t['warn']!;
    final stalled = frames is int && frames == c.lastFrames;
    if (frames is int) c.lastFrames = frames;
    c.stalledTicks = !muted && stalled ? c.stalledTicks + 1 : 0;
    c.zeroTicks = !muted && mic == 0 ? c.zeroTicks + 1 : 0;
    if (!c.recoveringMic && !muted) {
      // A stalled reader is different from a user who is speaking softly.
      // Retry the default microphone once on digital silence, and recover
      // again if the reader dies later in an otherwise healthy call.
      if (c.stalledTicks >= 3) {
        _finish(c, 'mic', 'end');
        return;
      }
      if (c.stalledTicks == 1 ||
          (!c.fellBack && c.zeroTicks >= min(2, warnAfter))) {
        c.zeroTicks = 0;
        c.fellBack = true;
        js.fire(_recoverMic(c));
      }
    }
    if (c.reconnecting) {
      c.outQuiet = 0;
      _set({'reconnecting': true, 'warn': '', 'stats': st});
      return;
    }
    c.outQuiet = recv > c.lastRecv && out < _quiet ? c.outQuiet + 1 : 0;
    c.lastRecv = recv;
    // Quiet PCM is still evidence of capture. Only flag sustained digital
    // silence after trying the fallback microphone.
    final warn = c.zeroTicks >= warnAfter
        ? 'mic'
        : c.outQuiet >= warnAfter
        ? 'out'
        : !c.heard && _elapsed - c.liveAt > warnAfter * 1000
        ? 'none'
        : '';
    final link = path?.call(c.peer, c.node);
    c.diagnostics.voice(
      rtt: link != null && link.rttMs > 0 &&
          (state.call?['reserveRoute'] == null || isInternetCall(link))
          ? link.rttMs
          : null,
      jitter: samples == 0 ? null : c.timing.jitterMs,
      loss: loss,
    );
    _set({
      'stats': {...st, 'reordered': c.reordered, 'missed': c.missed,
        'lossPercent': ?loss, 'voiceJitterMs': ?c.timing.jitterMs},
      'warn': warn,
      'relayRttMs': isInternetCall(link) && link!.rttMs > 0 ? link.rttMs : null,
    });
  }

  Future<void> start(String peer, {bool video = false, bool torTest = false}) async {
    if (_cur != null) throw RipploError('call_busy');
    if (!supported()) throw RipploError('call_unsupported');
    if (_micRequest != null) throw RipploError('call_busy');
    final request = _micRequest = Object();
    try {
      await ensureMic().timeout(const Duration(seconds: 45));
      if (!identical(_micRequest, request)) return;
    } catch (_) {
      if (!identical(_micRequest, request)) return;
      lastStage = 'microphone';
      throw RipploError('call_mic');
    } finally {
      if (identical(_micRequest, request)) _micRequest = null;
    }
    if (_cur != null) throw RipploError('call_busy');
    if (!supported()) throw RipploError('call_unsupported');
    if (!hasNeighbor(peer, null)) throw RipploError('call_no_link');
    final raw = random(_keyLen);
    lastStage = 'sending';
    retries = 0;
    final c = _Call(peer, 0, random(_idLen));
    c.wifiHandover = _offerHandover(peer);
    _cur = c;
    state.call = {
      'peer': peer,
      if (torTest) 'torTest': true,
      if (video) 'startCamera': true,
      if (video) 'videoRequested': true,
      'dir': 'out',
      'progress198': true,
      'status': 'ringing',
      'internetPath': _internetPath(c),
      'muted': false,
      'startedAt': 0,
      'id': c.idB64,
    };
    c.key = importCallKey(raw);
    if (c.done) return;
    c.ringUntil = _elapsed + _t['ring']!;
    c.ringTimer = Timer(
      Duration(milliseconds: _t['ring']!),
      () => _finish(c, c.presented ? 'noanswer' : 'unreachable', 'end'),
    );
    final offer = <String, Object?>{
        't': 'call',
        'k': 'offer',
        'progress198': 1,
        if (torTest) 'torTest': true,
        if (video) 'wantVideo': 1,
        if (c.wifiHandover) 'wifiRtc': 1,
        if (camera is FrameCamera) ...{'video': 1, 'hd': 1},
        if (camera is AndroidCallCamera && directConfig != null) ...{
          'directRtc': 1,
          'reopenVideo': 1,
          'scopedAck': 1,
          'scopedControl': 1,
          'scopedStart': 1,
        },
        'id': c.idB64,
        'key': b64(raw),
        'ts': js.now(),
    };
    bool pending() => identical(c, _cur) && !c.done && _ringing &&
        !c.reported && ringRemaining > 0;
    Future<void> sendOffer() async {
      if (!pending()) return;
      var ok = false;
      try {
        ok = await signal(peer, offer);
      } catch (_) {
        // Only a live, consented Internet session can retry this offer.
      }
      if (!pending()) return;
      if (ok) lastStage = 'submitted';
      if (state.call?['simplexCall'] == true && retries < 2) {
        // Retry an unsubmitted offer sooner. Keep the slower retry for
        // accepted offers so a delayed notification cannot cause a storm.
        final delay = retries == 0 ? (ok ? 2000 : 900) : 5000;
        if (ringRemaining > delay + 300) {
          c.retryOffer = Timer(Duration(milliseconds: delay), () {
            if (!pending()) return;
            retries++;
            js.fire(sendOffer());
          });
          return;
        }
      }
      if (!ok && lastStage != 'submitted') {
        lastStage = 'sendFailed';
        _finish(c, 'unreachable', 'end');
      }
    }
    js.fire(sendOffer());
  }

  // This acknowledges an incoming call UI or posted notification, never
  // a guaranteed audible tone (Android can be silent or in Do Not Disturb).
  void presented(String peer, String id, {bool blocked = false}) {
    final c = _cur;
    if (c == null || c.role != 1 || c.peer != peer || c.idB64 != id ||
        !_ringing || c.done || c.presented || ringRemaining == 0) {
      return;
    }
    if (blocked) {
      if (c.alertBlocked) return;
      c.alertBlocked = true;
      lastStage = 'alertBlocked';
      _report(c);
      return;
    }
    c.presented = true;
    c.alertBlocked = false;
    lastStage = 'presented';
    _report(c);
  }

  void _report(_Call c) {
    if (!c.progress || c.done || c.role != 1 || !_ringing ||
        !identical(c, _cur) || ringRemaining == 0) {
      return;
    }
    // Retain the wire type understood by older clients. A failed
    // presentation update gets one bounded retry, never a new call.
    final presented = c.presented;
    Future<void> send({bool retry = false}) async {
      if (!identical(c, _cur) || c.done || !_ringing ||
          c.presented != presented || ringRemaining == 0) {
        return;
      }
      var ok = false;
      try {
        ok = await signal(c.peer, {
          't': 'call', 'id': c.idB64,
          'k': presented ? 'presented198' : 'received198',
          if (c.alertBlocked) 'blocked211': true,
        });
      } catch (_) {
        // A route can change while submitting the acknowledgement.
      }
      if (!ok && presented && !retry && identical(c, _cur) && !c.done &&
          _ringing && ringRemaining > 1800) {
        c.progressRetry ??= Timer(const Duration(milliseconds: 1250),
            () => js.fire(send(retry: true)));
      }
    }
    js.fire(send());
  }

  void repeatProgress(String peer, String id) {
    final c = _cur;
    if (c != null && c.peer == peer && c.idB64 == id) _report(c);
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
    if (ts == null ||
        (!js.isFiniteNum(ts) ||
            (ts as num) > js.now() + 45000 ||
            js.now() - ts > _t['stale']!)) {
      return;
    }
    final cur = _cur;
    if (cur != null && msg['id'] == cur.idB64) {
      if (cur.peer == f) _report(cur);
      return;
    }
    final age = max(0, js.now() - ts.toInt());
    final remaining = _t['ring']! - age;
    if (remaining <= 0 || !_rememberOffer(f, id)) return;
    if (cur != null || !supported()) {
      js.fire(
        signal(f, {'t': 'call', 'k': 'decline', 'id': msg['id'], 'r': 'busy'}),
      );
      return;
    }
    // A native permission reply can arrive after this incoming call ends.
    _micRequest = null;
    final c = _Call(f, 1, id)..progress = msg['progress198'] == 1;
    lastStage = 'received';
    retries = 0;
    c.ringUntil = _elapsed + remaining;
    c.wifiHandover = !viaRelay && msg['wifiRtc'] == 1 && _offerHandover(f);
    if (viaRelay) c.preferRelayUntil = _elapsed + 60000;
    c.directCapable =
        camera is AndroidCallCamera &&
        directConfig != null &&
        msg['directRtc'] == 1;
    c.scopedAck = c.directCapable && msg['scopedAck'] == 1;
    c.scopedControl = c.directCapable && msg['scopedControl'] == 1;
    c.scopedStart = c.directCapable && msg['scopedStart'] == 1;
    c.reopenVideo = c.directCapable && msg['reopenVideo'] == 1;
    c.videoCapable = camera is FrameCamera && msg['video'] == 1;
    c.hd = c.videoCapable && msg['hd'] == 1;
    _cur = c;
    state.call = {
      'peer': f,
      'dir': 'in',
      if (viaRelay) 'relayOffer': true,
      if (msg['wantVideo'] == 1) 'videoRequested': true,
      'status': 'ringing',
      'internetPath': _internetPath(c),
      'muted': false,
      'startedAt': 0,
      'id': c.idB64,
    };
    c.key = importCallKey(raw);
    _report(c);
    if (viaRelay && relayAlert != null) {
      c.relayRinging = true;
      relayAlert!(f, c.idB64, 'ringing', ringRemaining);
    } else {
      notify(f);
    }
    c.ringTimer = Timer(
      Duration(milliseconds: remaining),
      () => _finish(c, 'missed', null),
    );
  }

  Future<void> onSignal(
    String f,
    Map<String, Object?> msg, {
    bool viaRelay = false,
  }) async {
    final k = msg['k'];
    if (k == 'end') {
      final id = _decode(msg['id'], _idLen);
      if (id != null) _rememberOffer(f, id);
    }
    if (k == 'offer') return _onOffer(f, msg, viaRelay);
    final c = _cur;
    if (c == null || c.peer != f || msg['id'] != c.idB64) return;
    if (k == 'received198' || k == 'presented198') {
      if (c.role != 0 || !_ringing || c.done || ringRemaining == 0 ||
          c.presented || c.answerUntil != 0 || viaRelay != (state.call?['simplexCall'] == true)) {
        return;
      }
      c.reported = true;
      c.presented = k == 'presented198';
      c.retryOffer?.cancel();
      c.alertBlocked = !c.presented && (c.alertBlocked || msg['blocked211'] == true);
      lastStage = c.presented ? 'presented' : c.alertBlocked ? 'alertBlocked' : 'received';
      _set({'remoteReceived': true, 'remotePresented': c.presented,
        'remoteBlocked': c.alertBlocked, 'rtcFailure': null});
      return;
    }
    if (k == 'accept' && c.role == 0 && _ringing) {
      if (c.answerUntil != 0 ? _elapsed >= c.answerUntil : ringRemaining == 0) {
        _finish(c, c.answerUntil != 0 ? 'unreachable' : 'noanswer', 'end');
        return;
      }
      c.wifiHandover =
          c.wifiHandover &&
          !viaRelay &&
          msg['wifiRtc'] == 1 &&
          allowWifiHandover?.call(f) == true;
      if (viaRelay) c.preferRelayUntil = _elapsed + 6000;
      c.directCapable =
          camera is AndroidCallCamera &&
          directConfig != null &&
          msg['directRtc'] == 1;
      c.scopedAck = c.directCapable && msg['scopedAck'] == 1;
      c.scopedControl = c.directCapable && msg['scopedControl'] == 1;
      c.scopedStart = c.directCapable && msg['scopedStart'] == 1;
      c.reopenVideo = c.directCapable && msg['reopenVideo'] == 1;
      c.videoCapable = camera is FrameCamera && msg['video'] == 1;
      c.hd = c.videoCapable && msg['hd'] == 1;
      await _begin(c);
    } else if (k == 'decline') {
      _finish(c, msg['r'] == 'busy' ? 'busy' : 'declined', null);
    } else if (k == 'end') {
      final failed =
          msg['r'] == 'transport' && state.call?['simplexCall'] == true;
      _finish(
        c,
        failed
            ? 'lost'
            : c.role == 1 && _ringing
            ? 'missed'
            : 'ended',
        null,
      );
    }
  }

  Future<void> accept() async {
    final c = _cur;
    if (c == null || c.role != 1 || !_ringing) return;
    if (ringRemaining == 0) {
      _finish(c, 'missed', null);
      return;
    }
    c.ringTimer?.cancel();
    c.wifiHandover = c.wifiHandover && _offerHandover(c.peer);
    js.fire(
      signal(c.peer, {
        't': 'call',
        'k': 'accept',
        if (c.wifiHandover) 'wifiRtc': 1,
        'id': c.idB64,
        if (c.videoCapable) 'video': 1,
        if (c.hd) 'hd': 1,
        if (c.directCapable) 'directRtc': 1,
        if (c.reopenVideo) 'reopenVideo': 1,
        if (c.scopedAck) 'scopedAck': 1,
        if (c.scopedControl) 'scopedControl': 1,
        if (c.scopedStart) 'scopedStart': 1,
      }),
    );
    await _begin(c);
  }

  void hangup() {
    _micRequest = null;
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
    void Function()? onAudio,
    void Function()? onVideo,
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
        if (identical(_cur, c) && !c.done && c.live && active?.call() != false) {
          if (image.plain.isNotEmpty && image.plain.first == directTag) {
            if (c.media?.receive(image.seq, image.plain) == true) {
              if (c.nativeMedia) c.lastRx = _elapsed;
              onVideo?.call();
            }
            return;
          }
          if (c.video?.receive(image.seq, image.plain) == true) {
            onVideo?.call();
          }
        }
      } catch (_) {}
      return;
    }
    if (c.nativeMedia) return;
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
    final seq = opened.seq;
    final pending = c.pendingVoice;
    if (pending != null) {
      if (pending.active?.call() == false) {
        c.discardPending();
      } else if (pending.seq == seq) {
        return; // A duplicate cannot postpone the deadline or get a receipt.
      } else if (seq > pending.seq) {
        _flushVoice(c);
      }
    }

    // WebRTC has unordered delivery. Decryption can also complete out of
    // order on an ordered relay. Hold at most one authenticated packet for
    // less than a PCM frame. An overdue stream must resume immediately.
    final elapsed = _elapsed - c.lastRx;
    if (c.heard && !c.reconnecting && pending == null &&
        seq == c.lastSeq + 1 && state.call?['repairRtc'] != true) {
      c.timing.observe(elapsed, frames.length);
    }
    // After two packet durations, waiting would delay concealment of a
    // real loss. Use only the remaining margin, never more than 18 ms.
    final wait = min(
      c.timing.reorderMs,
      frames.length * 2 * callFrame * 1000 ~/ callRate - elapsed,
    );
    onAudio?.call();
    if (relayPeer != null &&
        c.heard &&
        !c.reconnecting &&
        seq == c.lastSeq + 2 &&
        elapsed >= 0 &&
        wait > 0 &&
        (frames.length == callBatch || frames.length == fastCallBatch)) {
      c.pendingVoice = (
        seq: seq,
        active: active,
        play: () => _playVoice(c, seq, frames, node, true),
      );
      c.reorderTimer = Timer(
        Duration(milliseconds: wait),
        () => _flushVoice(c),
      );
      return;
    }
    _playVoice(c, seq, frames, node, relayPeer != null);
    if (c.pendingVoice != null) _flushVoice(c);
  }

  void _flushVoice(_Call c) {
    final pending = c.pendingVoice;
    c.discardPending();
    if (pending == null ||
        !identical(c, _cur) ||
        !c.live ||
        pending.active?.call() == false ||
        pending.seq <= c.lastSeq) {
      return;
    }
    if (pending.seq == c.lastSeq + 1) c.reordered++;
    c.timing.reset();
    pending.play();
  }

  void _playVoice(
    _Call c,
    int seq,
    List<Uint8List> frames,
    String? node,
    bool relay,
  ) {
    final now = _elapsed;
    if (c.heard) {
      final missing = seq - c.lastSeq - 1;
      if (state.call?['repairRtc'] != true) {
        c.lost += missing;
        c.missed += missing;
      }
      final Object? audio = c.audio;
      if (relay &&
          missing == 1 &&
          !c.reconnecting &&
          now - c.lastRx >= 0 &&
          now - c.lastRx <= 250 &&
          (frames.length == callBatch || frames.length == fastCallBatch) &&
          audio is LossConcealment) {
        audio.concealBatch(frames.length);
      }
    }
    c.lastRx = now;
    c.received++;
    c.lastSeq = seq;
    if (!c.heard) {
      _set({'firstVoiceFrameMs': max(0, now - c.liveAt)});
    }
    c.heard = true;
    c.goneAt = 0;
    if (c.reconnecting) {
      c.reconnecting = false;
      final repaired = state.call?['repairRtc'] == true;
      if (repaired) {
        c.stable = c.severeLoss = c.received = 0;
        c.slowTicks = 0;
        c.lost = 0;
        // Restore a small video stream before ramping back up normally.
        if (c.video != null && _quality(c).level > 0) c.video!.tick(1);
      }
      _set({
        'reconnecting': false,
        'repairRtc': false,
        if (repaired && c.video != null) 'videoLevel': c.video!.level,
      });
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
