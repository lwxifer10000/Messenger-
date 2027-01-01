import 'dart:async';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';
import '../ui_request_state.dart' show toast;
import 'dart:typed_data';
import 'dart:ui' as ui;
import '../../core/call_video.dart';

import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../shared_widgets.dart';
import 'app_icon.dart';
import 'call_controls.dart';
import '../../util/js_compat.dart' as js;

bool Function(String, Object?)? groupPipAction;
final callInPip = ValueNotifier<bool>(false);

class CallOverlay extends StatefulWidget {
  const CallOverlay({
    super.key,
    this.state,
    this.video,
    this.onRing,
    this.onSetMuted,
    this.onKeepAwake,
  });

  final RipploState? state;
  final CallVideo? video;
  final ValueChanged<bool>? onRing;
  final ValueChanged<bool>? onSetMuted;
  final ValueChanged<bool>? onKeepAwake;

  @override
  State<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends State<CallOverlay> {
  late final AppLifecycleListener _lifecycle;
  CallVideo? _video;
  static const _pip = MethodChannel('messenger/callPip');
  bool _pipSupported = false, _closing = false, _mirror = false;
  String? _pipId;
  bool? _pipMute;
  bool _pipLocked = false;
  int _pipRequest = 0;
  (String, bool)? _prepared;

  void _setMuted(bool muted) => (widget.onSetMuted ?? api.setMuted)(muted);

  void _prepareHome(CallInfo? call) {
    final id = call?.id;
    final next = call != null && id != null ? (id, call.muted) : null;
    final old = _prepared;
    if (next == old) return;
    _prepared = next;
    if (next != null && call != null) {
      js.fire(_pip.invokeMethod<void>('prepare', _params(call)));
    } else if (old != null) {
      js.fire(_pip.invokeMethod<void>('clear', {'id': old.$1}));
    }
  }

  Future<void> _prepare() async {
    try {
      final supported = await _pip.invokeMethod<bool>('supported') == true;
      if (mounted && supported) setState(() => _pipSupported = true);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted && prefs.getBool('callMirrorFront') == true) {
        setState(() => _mirror = true);
      }
    } catch (_) {}
  }

  Future<void> _toggleMirror() async {
    setState(() => _mirror = !_mirror);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('callMirrorFront', _mirror);
  }

  Map<String, Object?> _params(CallInfo c) => {
    'id': c.id,
    'muted': c.muted,
    'mic': t(c.muted ? 'callUnmute' : 'callMute'),
    'end': t('callEnd'),
  };

  void _leave() {
    _pipRequest++;
    _pipId = null;
    _pipLocked = false;
    _closing = false;
    callInPip.value = false;
    if (mounted) setState(() {});
  }

  Future<void> _enter(CallInfo call) async {
    if (_state.lockedCall || _pipId != null || call.id == null) return;
    final request = ++_pipRequest;
    bool current() => mounted && request == _pipRequest && _pipId == call.id;
    _pipId = call.id;
    _pipMute = call.muted;
    callInPip.value = true;
    setState(() {});
    // Draw the private compact content before Android captures the transition.
    await WidgetsBinding.instance.endOfFrame;
    if (!current()) return;
    if (_state.lockedCall || _pipLocked || _state.call?.id != call.id ||
        _state.call?.status != 'active') {
      _leave();
      return;
    }
    try {
      if (await _pip.invokeMethod<bool>('enter', _params(call)) == true) return;
    } catch (_) {}
    if (current()) {
      _leave();
      toast(t('callPipError'));
    }
  }

  Widget _compact(CallInfo? call) {
    final rc = context.rc;
    if (call == null || call.id != _pipId || call.status != 'active') {
      if (!_closing) {
        _closing = true;
        js.fire(_pip.invokeMethod<void>('finish', {'id': _pipId}));
      }
      return ColoredBox(color: rc.bg);
    }
    if (_pipMute != call.muted) {
      _pipMute = call.muted;
      js.fire(_pip.invokeMethod<void>('update', _params(call)));
    }
    final peer = (_state.lockedCall && _state.settings.privateAlerts) || _state.hidesChat(call.peer) ? null : _state.contact(call.peer);
    final video = _video;
    final avatar = Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Avatar(name: peer?.name, photo: peer?.avatar, size: 80),
      ),
    );
    return ColoredBox(
      color: rc.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (video == null)
            avatar
          else
            ValueListenableBuilder<Uint8List?>(
              valueListenable: video.remote,
              builder: (_, frame, _) =>
                  frame == null ? avatar : _Frame(frame, thumbnail: true),
            ),
          Positioned(
            bottom: 6,
            left: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xB0000000),
                borderRadius: BorderRadius.circular(kRadiusButton),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CallGlyph(
                      call.muted ? CallSymbol.muted : CallSymbol.mic,
                      const Color(0xFFFFFFFF),
                      size: 14,
                    ),
                    const SizedBox(width: 4),
                    if (call['reconnecting'] == true)
                      Semantics(
                        liveRegion: true,
                        label: t(_recoveryLabel(call)),
                        child: const Lucide(
                          LucideIcons.refreshCw,
                          size: 15,
                          color: Color(0xFFFFFFFF),
                        ),
                      )
                    else
                      _CallClock(
                        call,
                        const TextStyle(fontSize: 12, color: Color(0xFFFFFFFF)),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (call['cameraOn'] == true)
            Positioned(
              top: 6,
              right: 6,
              child: CallGlyph(CallSymbol.video, rc.ok, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _mic(CallInfo c) => CallButton(
    key: const ValueKey('callMic'),
    symbol: c.muted ? CallSymbol.muted : CallSymbol.mic,
    label: t(c.muted ? 'callUnmute' : 'callMute'),
    toggled: c.muted,
    onTap: () => _setMuted(!c.muted),
  );

  Future<void> _outputs(CallInfo call) async {
    final id = call.id;
    if (id == null || _state.call?.id != id) return;
    final speaker = call['speaker'];
    await _picker.currentState?.open(
      api.core.calls.outputs(id),
      Listenable.merge([_state, callInPip]),
      () => mounted && _state.ready && !_state.lockedCall && !callInPip.value &&
          _state.call?.id == id && _state.call?.status == 'active' &&
          _state.call?['speaker'] == speaker,
    );
  }

  Widget _speaker(CallInfo c) => CallButton(
    key: const ValueKey('callSpeaker'),
    onLongPress: () => _outputs(c),
    symbol: CallSymbol.speaker,
    label: t('callSpeaker'),
    toggled: c['speaker'] == true,
    onTap: () async {
      final ok = await api.core.calls.speaker(c['speaker'] != true);
      if (!ok && mounted && c.id == _state.call?.id) toast(t('callRouteError'));
    },
  );

  Widget _hangUp({bool incoming = false}) => CallButton(
    key: const ValueKey('callHangUp'),
    symbol: CallSymbol.hangUp,
    incoming: incoming,
    label: t(incoming ? 'callDecline' : 'callEnd'),
    onTap: () => api.hangUp(),
  );

  Widget _miniButton(CallInfo c) => CallButton(
    symbol: CallSymbol.pip,
    label: t('callPip'),
    onTap: () => _enter(c),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onPause: () {
        final call = _state.call;
        if (call?['startCamera'] == true) call!['startCamera'] = false;
        _video?.stop();
      },
      onResume: () {
        // Android may resume before sending PiP exit. Keep any queued
        // controls from the locked surface inert until that exit arrives.
        if (!_pipLocked) _video?.restoreView();
        if (_state.call?.dir == 'in') setState(() {});
      },
    );
    _pip.setMethodCallHandler((action) async {
      if (!mounted) return;
      if (groupPipAction?.call(action.method, action.arguments) == true) return;
      if (action.method == 'entered') {
        final call = _state.call;
        if (call == null ||
            call.status != 'active' ||
            _state.lockedCall ||
            call.id != action.arguments ||
            _prepared?.$1 != call.id) {
          js.fire(_pip.invokeMethod<void>('finish', {'id': action.arguments}));
          return;
        }
        _pipId = call.id;
        _pipMute = call.muted;
        callInPip.value = true;
        setState(() {});
        return;
      }
      if (_pipId == null || action.arguments != _pipId) return;
      if (action.method == 'dismiss') {
        _prepareHome(null);
        if (_state.call?.id == _pipId && _state.call?.status == 'active') {
          _video?.dismissVideo();
        }
        _leave();
        return;
      }
      if (action.method == 'exit') {
        if (_pipLocked && _state.call?.id == _pipId &&
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
          _video?.restoreView();
        }
        _leave();
        return;
      }
      if (_state.call?.id != _pipId || _state.call?.status != 'active') return;
      switch (action.method) {
        case 'lock':
          _pipLocked = true;
          _setMuted(true);
          _video?.dismissVideo();
        case 'mute':
          _setMuted(true);
        case 'unmute':
          if (!_pipLocked && !_state.lockedCall) _setMuted(false);
        case 'end':
          api.hangUp();
      }
    });
    js.fire(_prepare());
  }

  bool _details = false;
  bool _selfFirst = false;
  String? _displayCall;
  bool? _ringing;
  bool? _awake;

  RipploState get _state => widget.state ?? api.state;

  @override
  void dispose() {
    _prepareHome(null);
    _pip.setMethodCallHandler(null);
    if (_pipId != null) {
      js.fire(_pip.invokeMethod<void>('finish', {'id': _pipId}));
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => callInPip.value = false,
      );
    }
    _lifecycle.dispose();
    _video?.stop();
    _ring(false);
    _awake = null;
    _keepAwake(false);
    super.dispose();
  }

  void _ring(bool on) {
    if (_ringing == on) return;
    _ringing = on;
    final f = widget.onRing;
    if (f != null) {
      f(on);
    } else {
      final bridge = mesh;
      if (on && bridge is MeshBridge) {
        js.fire(bridge.startRingFor(api.core.calls.ringRemaining));
      } else {
        js.fire(on ? mesh.startRing() : mesh.stopRing());
      }
    }
  }

  void _keepAwake(bool on) {
    if (_awake == on) return;
    _awake = on;
    final f = widget.onKeepAwake;
    if (f != null) {
      f(on);
    } else {
      js.fire(mesh.keepAwake(on));
    }
  }

  String _recoveryLabel(CallInfo call) {
    if (call['repairRtc'] != true) return 'callReconnecting';
    return call['wifiHandover'] == true && call['simplexCall'] != true
        ? 'callWifiHandover'
        : 'callRtcRecovery';
  }

  String _status(CallInfo c) {
    if (c.dir == 'out' && c['progress198'] == true) {
      if (c.status == 'ringing') {
        if (c['remoteAnswer216'] == true) return t('callConnecting');
        if (c['remotePresented'] == true) return t('remoteRinging198');
        if (c['remoteBlocked'] == true) return t('blockedAlert211');
        if (c['remoteReceived'] == true) return t('remoteReceived198');
        return t('dialing198');
      }
      if (c.status == 'ended' && c.reason == 'unreachable' &&
          c['remoteAnswer216'] == true && c.startedAt == 0) {
        return locale.value == 'ro'
            ? 'A răspuns, dar conexiunea a eșuat'
            : 'Answered, but connection failed';
      }
      if (c.status == 'ended' && c.reason == 'unreachable' &&
          c['remotePresented'] != true && c['rtcFailure'] == null &&
          c.startedAt == 0) {
        if (c['remoteBlocked'] == true) return t('blockedAlert211');
        return t(c['remoteReceived'] == true ? 'noAlert198' : 'noReceipt198');
      }
    }
    if (c.status == 'ended' &&
        c['simplexCall'] == true &&
        (c.reason == 'unreachable' || c.reason == 'lost')) {
      if (c.startedAt != 0) return t('call_lost');
      return t(switch (c['rtcFailure']) {
        'engine' => 'rtcEngineFailed',
        'turn' => 'rtcUnverified',
        'gather' => 'rtcGatherFailed',
        'sdp' => 'rtcSdpFailed',
        'signal' => 'rtcSignalFailed',
        'peer' => 'rtcPeerFailed',
        _ => 'callDirectFailed',
      });
    }
    if (c.status == 'ended') return t('call_${c.reason}');
    if (c.status == 'connecting') {
      if (c['reserveRoute'] != null) return c['reserveRoute'] as String;
      return t(c['retryingIce'] == true ? 'rtcRetrying' : 'callConnecting');
    }
    if (c['videoRequested'] == true) {
      return t(c.dir == 'in' ? 'incomingVideoCall' : 'videoCall');
    }
    return t(c.dir == 'in' ? 'incomingCall' : 'calling');
  }

  final _picker = GlobalKey<CallOutputPickerState>();

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      _callSurface(context),
      CallOutputPicker(key: _picker),
    ],
  );

  Widget _callSurface(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale]),
    builder: (context, _) {
      final c = _state.call;
      _keepAwake(c != null && c.status != 'ended');
      final incoming = c != null && c.status == 'ringing' && c.dir == 'in';
      _ring(incoming);
      if (incoming && c.id != null && identical(_state, api.state)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(_state, api.state) &&
              WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
            api.core.calls.presented(c.peer, c.id!);
          }
        });
      }
      if (_pipId != null) return _compact(c);
      if (_pipSupported) {
        final eligible =
            c?.status == 'active' &&
            !_state.lockedCall &&
            (c?['cameraOn'] == true || (_video?.receivedFps ?? 0) > 0) &&
            _video?.audioOnly != true;
        _prepareHome(eligible ? c : null);
      }
      if (c == null) return const SizedBox.shrink();
      if (_displayCall != c.id || c['cameraOn'] != true) {
        _selfFirst = false;
        _displayCall = c.id;
      }
      final mini = _pipSupported && c.status == 'active' && !_state.lockedCall;
      final peer = (_state.lockedCall && _state.settings.privateAlerts) || _state.hidesChat(c.peer) ? null : _state.contact(c.peer);
      final rc = context.rc;
      final pad = MediaQuery.paddingOf(context);
      final body = RipploText.body;
      final grey = rs(context, body.copyWith(fontSize: 16), rc.text2);
      final recovery = _recoveryLabel(c);
      final localRoute = switch (c['callMedium']) {
        'lan' => 'Wi-Fi LAN',
        'wifi-direct' => 'Wi-Fi Direct',
        'wifi-aware' => 'Wi-Fi Aware',
        'l2cap' || 'ble' => 'Bluetooth',
        _ => null,
      };
      final privateMedia = c['simplexCall'] == true && identical(_state, api.state)
          ? api.core.rtc.activeMediaFor(c.peer) : null;
      final route = privateMedia?.name ?? c['reserveRoute'] as String? ?? (c['torTest'] == true
          ? 'Tor · Test'
          : c['directRtc'] == true
          ? (c['viaTurn'] == true ? 'WebRTC · TURN' : 'WebRTC')
          : c['simplexCall'] == true
          ? 'SimpleX · WebRTC P2P'
          : switch (c['internetPath']) {
              'mobile' => t('routeMobile'),
              'internet' => t('callInternet'),
              _ => localRoute,
            });
      final raw = c.stats;
      final stats = raw == null
          ? null
          : <String, Object?>{
              ...raw,
              if (c.muted || raw['track'] == 'ended' || raw['track'] == 'none')
                'track': t('callStreamOff')
              else if (raw['track'] == 'live')
                'track': t('callTrackLive'),
              if (raw['ctx'] == 'running')
                'ctx': t('callAudioRunning')
              else if (raw['ctx'] == 'none')
                'ctx': t('callStreamOff'),
            };
      final report = c['simplexCall'] == true && identical(_state, api.state)
          ? api.core.rtc.torReport : null;
      final directRtt = stats?['roundTripMs'];
      final relayRtt = privateMedia != null
          ? privateMedia.rttMs : (c['relayRttMs'] ?? report?['rttMs']);
      final rtt = c['directRtc'] == true ? directRtt : relayRtt;
      final loss = stats?['lossPercent'];
      final jitter = stats?['voiceJitterMs'];
      final poorLink = (loss is int && loss >= 10) ||
          (rtt is int && rtt >= 700) || (jitter is int && jitter >= 40);
      final weakLabel = locale.value == 'ro' ? 'Conexiune slabă' : 'Weak connection';
      final latency = [
        if (route != null && rtt is int && rtt > 0)
          t('callRoundTrip', {'ms': rtt}),
        if (jitter is int) t('callVoiceJitter', {'ms': jitter}),
        if (loss is int) t('loss210', {'n': loss}),
      ].join(' · ');
      final concealed = stats?['concealed'] ?? 0;
      final dropped = stats?['playoutDrops'] ?? 0;
      final voiceRecovery = concealed != 0 || dropped != 0
          ? t('callVoiceRecovery', {'concealed': concealed, 'dropped': dropped})
          : '';
      final voiceGaps =
          stats != null &&
              ((stats['reordered'] as int? ?? 0) > 0 ||
                  (stats['missed'] as int? ?? 0) > 0)
          ? t('callVoiceGaps', stats)
          : '';
      final warn = c.warn;
      _video = c.status == 'active' && c['videoCapable'] == true
          ? widget.video ?? api.core.calls.video
          : null;
      final video = _video;
      if (video != null) {
        final cameraOn = c['cameraOn'] == true;
        final pending = !cameraOn && c['cameraPending'] == true;
        final warning = c['reconnecting'] == true
            ? recovery
            : report?['torVideoRetrying'] == true
            ? 'callTorVideoRetrying'
            : c['videoProblem'] as String? ??
                  (warn != null && warn != '' && warn != false
                      ? 'callWarn_$warn'
                      : null);
        return Semantics(
          container: true,
          scopesRoute: true,
          explicitChildNodes: true,
          namesRoute: true,
          label: peer?.name,
          child: ColoredBox(
            color: rc.bg,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Column(
                  children: [
                    Text(
                      peer?.name ?? 'Messenger',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: rs(context, RipploText.h1.copyWith(fontSize: 22)),
                    ),
                    const SizedBox(height: 4),
                    Pressable(
                      onTap: () => setState(() => _details = !_details),
                      label: t('callAudioDetails'),
                      toggled: _details,
                      radius: 12,
                      builder: (_, _) => Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _CallClock(c, grey),
                              if (route != null)
                                Text(
                                  '   ·   $route',
                                  style: grey.copyWith(color: rc.accent),
                                ),
                              if (c['audioRate'] is int &&
                                  c['directRtc'] != true)
                                Text(
                                  "   ·   ${t('callAudioRate', {'rate': (c['audioRate'] as int) ~/ 1000})}",
                                  style: grey,
                                ),
                              const SizedBox(width: 6),
                              Lucide(
                                LucideIcons.pulse,
                                size: 15,
                                color: poorLink ? rc.accent : rc.text2,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_details && stats != null)
                      Text(
                        [
                          if (cameraOn || video.receivedFps > 0)
                            t('callVideoRates', {
                              'out': _sentRate(c, video),
                              'in': video.receivedFps,
                            }),
                          if (report != null && c['reserveRoute'] != null)
                            'Tor ↑${report["torTxKbps"]} ↓${report["torRxKbps"]} kb/s',
                          if (latency.isNotEmpty) latency,
                          if (voiceGaps.isNotEmpty) voiceGaps,
                          if (voiceRecovery.isNotEmpty) voiceRecovery,
                          if (c['directRtc'] != true) t('callStats', {...stats}),
                        ].join('\n'),
                        style: grey.copyWith(fontSize: 12),
                        maxLines: voiceGaps.isEmpty && voiceRecovery.isEmpty ? 5 : 6,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: ValueListenableBuilder<Uint8List?>(
                          valueListenable: video.remote,
                          builder: (_, remote, _) => Stack(
                            fit: StackFit.expand,
                            children: [
                              ValueListenableBuilder<Uint8List?>(
                                valueListenable: video.local,
                                builder: (_, local, _) {
                                  if (local == null && remote == null) {
                                    return Center(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Avatar(
                                          name: peer?.name,
                                          photo: peer?.avatar,
                                          size: 112,
                                        ),
                                      ),
                                    );
                                  }
                                  Widget feed(bool self, bool small) => _Frame(
                                    self ? local! : remote!,
                                    key: ValueKey(self ? 'self' : 'peer'),
                                    mirror: self && _mirror && video.front,
                                    thumbnail: small,
                                  );
                                  final self =
                                      remote == null ||
                                      local != null && _selfFirst;
                                  return Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      feed(self, false),
                                      if (remote != null && local != null)
                                        Align(
                                          alignment: Alignment.bottomRight,
                                          child: FractionallySizedBox(
                                            widthFactor: .29,
                                            heightFactor: .29,
                                            child: Pressable(
                                              key: const ValueKey(
                                                'callThumbnail',
                                              ),
                                              label: t(
                                                self
                                                    ? 'callShowPeer'
                                                    : 'callShowSelf',
                                              ),
                                              radius: 14,
                                              onTap: () => setState(
                                                () => _selfFirst = !self,
                                              ),
                                              builder: (_, _) => ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      kRadiusButton,
                                                    ),
                                                child: ColoredBox(
                                                  color: rc.surface2,
                                                  child: feed(!self, true),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                              if (report != null && c.id != null &&
                                  api.core.rtc.canRetryTorVideo)
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: RBtn(
                                    text: t('callTorVideoRetry'),
                                    onTap: () => api.core.rtc.retryTorVideo(c.id!),
                                  ),
                                ),
                              if (mini)
                                Positioned(
                                  top: 8,
                                  left: 8,
                                  child: _miniButton(c),
                                ),
                              if (cameraOn && video.front)
                                Positioned(
                                  left: 8,
                                  bottom: 8,
                                  child: CallButton(
                                    symbol: CallSymbol.mirror,
                                    label: t('callMirror'),
                                    toggled: _mirror,
                                    onTap: () => js.fire(_toggleMirror()),
                                  ),
                                ),
                              if (cameraOn || remote != null)
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  left: mini ? 60 : 8,
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: _VideoStatus(video, c, privateMedia?.name),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (warning != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            t(warning),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: grey,
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                    CallControls(
                      children: [
                        _mic(c),
                        if (c['speaker'] is bool) _speaker(c),
                        CallButton(
                          key: const ValueKey('callCamera'),
                          symbol: pending
                              ? CallSymbol.pending
                              : cameraOn
                              ? CallSymbol.video
                              : CallSymbol.videoOff,
                          label: t(
                            pending
                                ? 'callCancelCheck'
                                : cameraOn
                                ? 'callCameraOff'
                                : 'callCameraOn',
                          ),
                          toggled: cameraOn || pending,
                          onTap: video.toggle,
                        ),
                        if (cameraOn)
                          CallButton(
                            key: const ValueKey('callSwap'),
                            symbol: CallSymbol.swap,
                            label: t('callCameraSwitch'),
                            onTap: video.switchCamera,
                          ),
                        _hangUp(),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      final short = MediaQuery.sizeOf(context).height - pad.vertical < 500;
      return Semantics(
        container: true,
        scopesRoute: true,
        explicitChildNodes: true,
        namesRoute: true,
        label: peer?.name,
        child: ColoredBox(
          color: rc.bg,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              24 + pad.left,
              pad.top + (short ? 12 : 72),
              24 + pad.right,
              pad.bottom + (short ? 12 : 56),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Keep the controls pinned while long call details scroll.
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: gapped(
                        [
                          if (mini) _miniButton(c),
                          Avatar(
                            name: peer?.name,
                            photo: peer?.avatar,
                            size: short ? 64 : 112,
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              peer?.name ?? 'Messenger',
                              textAlign: TextAlign.center,
                              style: rs(
                                context,
                                RipploText.h1.copyWith(fontSize: 26),
                              ),
                            ),
                          ),
                          Semantics(
                            liveRegion: true,
                            child: Nudge(
                              -1,
                              child: c.status == 'active'
                                  ? c['reconnecting'] == true
                                        ? Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text('↻  ', style: grey),
                                              Flexible(child: Text(
                                                t(recovery),
                                                style: grey,
                                                textAlign: TextAlign.center,
                                              )),
                                            ],
                                          )
                                        : _CallClock(c, grey)
                                  : Text(_status(c), style: grey),
                            ),
                          ),
                          if (route != null && c.status != 'ended')
                            Text(poorLink ? '$route · $weakLabel' : route,
                                style: grey.copyWith(color: rc.accent)),
                          if (c.status == 'active' &&
                              const {
                                'callDirectUnavailable',
                                'callAwareUnavailable',
                                'callVideoNetwork',
                              }.contains(c['videoProblem']))
                            Text(
                              t(c['videoProblem'] as String),
                              style: grey,
                              textAlign: TextAlign.center,
                            ),
                          if (warn != null && warn != false && warn != '')
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 290),
                              child: Text(
                                t('callWarn_$warn'),
                                textAlign: TextAlign.center,
                                style: grey.copyWith(letterSpacing: -.04),
                              ),
                            ),
                          if (c.status == 'active' && stats != null)
                            SizedBox(
                              width: double.infinity,
                              child: Text(
                                [
                                  if (latency.isNotEmpty) latency,
                                  if (voiceGaps.isNotEmpty) voiceGaps,
                                  if (voiceRecovery.isNotEmpty) voiceRecovery,
                                  if (c['directRtc'] != true)
                                    t('callStats', {...stats}).replaceAll(RegExp(r' {2,}'), ' '),
                                ].join('\n'),
                                textAlign: TextAlign.left,
                                style: rs(
                                  context,
                                  body.copyWith(
                                    fontSize: 12,
                                    letterSpacing: -.03,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                  rc.text2,
                                ),
                              ),
                            ),
                        ],
                        8,
                        vertical: true,
                      ),
                    ),
                  ),
                ),
                if (c.status != 'ended')
                  CallControls(
                    incoming: incoming,
                    children: incoming
                        ? [
                            _hangUp(incoming: true),
                            CallButton(
                              symbol: CallSymbol.answer,
                              incoming: true,
                              label: t('callAnswer'),
                              onTap: () async {
                                if (mounted && _state.call?.id == c.id) {
                                  await api.acceptCall();
                                }
                              },
                            ),
                          ]
                        : [
                            _mic(c),
                            if (c['speaker'] is bool) _speaker(c),
                            _hangUp(),
                          ],
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _CallClock extends StatefulWidget {
  const _CallClock(this.call, this.style);

  final CallInfo call;
  final TextStyle style;

  @override
  State<_CallClock> createState() => _CallClockState();
}

class _CallClockState extends State<_CallClock> {
  Timer? _tick;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _schedule(state);
        if (_tick != null) setState(() {});
      },
    );
    _schedule(WidgetsBinding.instance.lifecycleState);
  }

  void _schedule(AppLifecycleState? state) {
    _tick?.cancel();
    _tick = null;
    if (state == null ||
        state == AppLifecycleState.resumed ||
        callInPip.value) {
      _tick = Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  String _clock(CallInfo c) {
    final s = c.startedAt == 0
        ? 0
        : ((js.now() - c.startedAt) / 1000).floor().clamp(0, 1 << 40);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) =>
      Text(_clock(widget.call), style: widget.style);
}

// A rendered camera preview is not a measurement of the WebRTC sender.
String _sentRate(CallInfo call, CallVideo video) {
  if (call['directRtc'] != true) return '${video.sentFps}';
  if (call['cameraOn'] != true) return '0';
  final data = call['videoStats'] as Map?;
  return data?['fps']?.toString() ?? '–';
}

class _VideoStatus extends StatefulWidget {
  const _VideoStatus(this.video, this.call, this.route);
  final String? route;
  final CallVideo video;
  final CallInfo call;

  @override
  State<_VideoStatus> createState() => _VideoStatusState();
}

class _VideoStatusState extends State<_VideoStatus> {
  bool details = false;
  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final video = widget.video;
    final stats = call['cameraOn'] == true || call['frameTransport'] == true ? call['videoStats'] as Map? : null;
    final rate = _sentRate(call, video);
    final path = video.medium?.call() ?? call['internetPath'];
    final adapter = call['directRtc'] == true ? call['mediaRoute'] : null;
    // A Wi-Fi adapter can carry a LAN, Wi-Fi Direct or an internet call.
    final medium = adapter == 'wifi' && path is String && isCallWifi(path)
        ? path
        : adapter ?? path;
    final limited =
        call['directRtc'] == true &&
        call['cameraOn'] == true &&
        call['uploadLimited'] == true;
    final local = const {'lan', 'wifi-direct', 'wifi-aware'}.contains(medium);
    final connection = switch (medium) {
      'lan' => 'Wi-Fi LAN',
      'wifi' => 'Wi-Fi',
      'wifi-direct' => 'Wi-Fi Direct',
      'wifi-aware' => 'Wi-Fi Aware',
      'mobile' => t('routeMobile'),
      'vpn' => 'VPN',
      'ethernet' => 'Ethernet',
      _ => t('callInternet'),
    };
    final transport = call['directRtc'] == true
        ? (call['viaTurn'] == true ? 'TURN' : null)
        : local
        ? null
        : call['simplexCall'] == true
        ? (widget.route ?? call['reserveRoute'] as String? ?? 'WebRTC')
        : null;
    final network = [connection, ?transport].join(' · ');
    final rateStyle = rs(
      context,
      RipploText.sub.copyWith(fontSize: 12),
      const Color(0xFFE0E6F0),
    );
    const arrow = LucideData('CallDirection', [
      0,
      12,
      4,
      1,
      12,
      20,
      0,
      5,
      13,
      1,
      12,
      20,
      1,
      19,
      13,
    ]);
    final label = t('callVideoRates', {'out': rate, 'in': video.receivedFps});
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => details = !details),
      child: Semantics(
        button: true,
        label: [network, label, if (limited) t('callUploadLimited')].join(', '),
        excludeSemantics: true,
        child: Container(
          key: const ValueKey('callVideoStatus'),
          constraints: const BoxConstraints(minHeight: kBtnMin),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xDB17191E),
            borderRadius: BorderRadius.circular(kRadiusButton),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Lucide(
                      local || medium == 'wifi'
                          ? LucideIcons.wifi
                          : LucideIcons.radioTower,
                      color: const Color(0xFFFFFFFF),
                      size: 14,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      network,
                      style: rs(
                        context,
                        RipploText.sub.copyWith(fontSize: 13),
                        const Color(0xFFFFFFFF),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Lucide(arrow, size: 14, color: const Color(0xFF91CCFF)),
                    Text(
                      '${video.receivedFps}',
                      key: const ValueKey('receivedFps'),
                      style: rateStyle,
                    ),
                    const SizedBox(width: 5),
                    RotatedBox(
                      quarterTurns: 2,
                      child: Lucide(
                        arrow,
                        size: 14,
                        color: const Color(0xFF91CCFF),
                      ),
                    ),
                    Text(
                      '$rate FPS',
                      key: const ValueKey('sentFps'),
                      style: rateStyle,
                    ),
                  ],
                ),
                if (details) ...[
                  const SizedBox(height: 4),
                  if (stats == null)
                    Text(t('videoStatsWait'), style: rateStyle)
                  else ...[
                    if (stats['codec'] != null || stats['kbps'] != null)
                      Text(
                        [
                          if (stats['codec'] != null) stats['codec'],
                          if (stats['kbps'] != null) "${stats['kbps']} kbps",
                        ].join(' · '),
                        style: rateStyle,
                      ),
                    if (stats['width'] != null && stats['height'] != null)
                      Text(
                        "TX ${stats['width']} × ${stats['height']}",
                        style: rateStyle,
                      ),
                    if (stats['rxWidth'] != null && stats['rxHeight'] != null)
                      Text(
                        "RX ${stats['rxWidth']} × ${stats['rxHeight']}",
                        style: rateStyle,
                      ),
                    if (stats['rxKbps'] != null)
                      Text("RX ${stats['rxKbps']} kbps", style: rateStyle),
                    if (stats['targetHeight'] is int)
                      Text("TX → ${stats['targetHeight']}p"
                          "${stats['jpegQuality'] is int ? ' · Q${stats['jpegQuality']}' : ''}",
                          style: rateStyle),
                    if (stats['targetKbps'] is int)
                      Text("TX target ${stats['targetKbps']} kbps", style: rateStyle),
                    if (stats['rxCodec'] is String)
                      Text("RX ${stats['rxCodec']}", style: rateStyle),
                    if (stats['decoderLimited'] == true)
                      Text('RX → TX ↓', style: rateStyle),
                    if (stats['codecRecoveries'] is int)
                      Text("Codec ↻ ${stats['codecRecoveries']}", style: rateStyle),
                    if (stats['torVideoAckKbps'] is int)
                      Text("ACK ${stats['torVideoAckKnown'] == 0 ? '—' : '${stats['torVideoAckKbps']} kbps'} · ${stats['torVideoPending'] ?? 0}/${stats['torVideoWindowLimit'] ?? 3}",
                          style: rateStyle),
                    if (stats['videoRtt'] != null || call['relayRttMs'] != null)
                      Text("RTT ${stats['videoRtt'] ?? call['relayRttMs']} ms", style: rateStyle),
                    if (stats['inputFps'] != null)
                      Text(
                        t('videoInputRate', {'n': stats['inputFps']}),
                        style: rateStyle,
                      ),
                    if (stats['cameraCap'] != null)
                      Text(
                        t('videoCameraCap', {'n': stats['cameraCap']}),
                        style: rateStyle,
                      ),
                    if (stats['cap'] != null &&
                        stats['cameraCap'] != stats['cap'])
                      Text(
                        t('videoFpsCap', {'n': stats['cap']}),
                        style: rateStyle,
                      ),
                    if (stats['reason'] == 'cpu')
                      Text(t('videoCpuLimit'), style: rateStyle),
                    if (stats['deviceLimited'] == true)
                      Text(t('callVideoDevice'), style: rateStyle),
                  ],
                ],
                if (limited)
                  Text(
                    t('callUploadLimited'),
                    style: rateStyle.copyWith(color: const Color(0xFFFFCF85)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Decode at most one frame at a time without retaining private call images in
// Flutter's global image cache. Mirror only the local preview on request.
class _Frame extends StatefulWidget {
  const _Frame(
    this.bytes, {
    super.key,
    this.thumbnail = false,
    this.mirror = false,
  });
  final bool mirror;
  final bool thumbnail;
  final Uint8List bytes;

  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  ui.Image? image;
  Uint8List? previousTexture;
  int turns = 0;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(_Frame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (isTexture(oldWidget.bytes) && !isTexture(widget.bytes)) {
      previousTexture = oldWidget.bytes;
    }
    if (!busy && oldWidget.bytes != widget.bytes) _decode();
  }

  Future<void> _decode() async {
    if (isTexture(widget.bytes)) {
      image?.dispose();
      image = null;
      previousTexture = null;
      return;
    }
    busy = true;
    final bytes = widget.bytes;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(
        Uint8List.sublistView(bytes, 1),
      );
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (!mounted || width > 1280 || height > 720) return;
      final small = widget.thumbnail && width > 320;
      codec = await descriptor.instantiateCodec(
        targetWidth: small ? 320 : width,
        targetHeight: small
            ? (height * 320 / width).round().clamp(1, 720)
            : height,
      );
      final frame = await codec.getNextFrame();
      if (!mounted || isTexture(widget.bytes)) {
        frame.image.dispose();
        return;
      }
      setState(() {
        image?.dispose();
        previousTexture = null;
        image = frame.image;
        turns = bytes.first;
      });
    } catch (_) {
      // Ignore a malformed frame without interrupting audio.
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
      busy = false;
      if (mounted && widget.bytes != bytes) unawaited(_decode());
    }
  }

  @override
  void dispose() {
    image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = isTexture(widget.bytes) ? widget.bytes : previousTexture;
    final orientation = surface?[2] ?? turns;
    // Reserve the upright rectangle before rotating. SurfaceTexture may
    // already contain a quarter turn, independent of the sender's posture.
    final upright = surface == null
        ? RotatedBox(
            quarterTurns: orientation,
            child: RawImage(image: image, fit: BoxFit.contain),
          )
        : Center(
            child: AspectRatio(
              aspectRatio: textureUprightAspect(surface),
              child: RotatedBox(
                quarterTurns: textureQuarterTurns(surface),
                child: Transform.flip(
                  flipX: surfaceMirrored(surface),
                  child: Texture(
                    textureId: ByteData.sublistView(surface).getUint64(3),
                  ),
                ),
              ),
            ),
          );
    return widget.mirror
        ? Transform.flip(flipX: true, child: upright)
        : upright;
  }
}
