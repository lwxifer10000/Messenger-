import 'dart:async';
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
import '../../util/js_compat.dart' as js;

class CallOverlay extends StatefulWidget {
  const CallOverlay({
    super.key,
    this.state,
    this.video,
    this.onRing,
    this.onKeepAwake,
  });

  final RipploState? state;
  final CallVideo? video;
  final ValueChanged<bool>? onRing;
  final ValueChanged<bool>? onKeepAwake;

  @override
  State<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends State<CallOverlay> {
  late final AppLifecycleListener _lifecycle;
  CallVideo? _video;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: () => _video?.stop());
  }

  bool _details = false;
  bool? _ringing;
  bool? _awake;

  RipploState get _state => widget.state ?? api.state;

  @override
  void dispose() {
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
      js.fire(on ? mesh.startRing() : mesh.stopRing());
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

  String _status(CallInfo c) {
    if (c.status == 'ended') return t('call_${c.reason}');
    if (c.status == 'connecting') return t('callConnecting');
    return t(c.dir == 'in' ? 'incomingCall' : 'calling');
  }

  Widget _round(
    BuildContext context, {
    required LucideData icon,
    required double size,
    required Color bg,
    required Color fg,
    required String label,
    required VoidCallback onTap,
    bool? toggled,
  }) => Pressable(
    onTap: onTap,
    label: label,
    toggled: toggled,
    radius: 34,
    builder: (_, _) => Container(
      width: 68,
      height: 68,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Lucide(icon, size: size, color: fg),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale]),
    builder: (context, _) {
      final c = _state.call;
      _keepAwake(c != null && c.status != 'ended');
      final incoming = c != null && c.status == 'ringing' && c.dir == 'in';
      _ring(incoming);
      if (c == null) return const SizedBox.shrink();
      final peer = _state.contact(c.peer);
      final rc = context.rc;
      final pad = MediaQuery.paddingOf(context);
      final body = RipploText.body;
      final grey = rs(context, body.copyWith(fontSize: 16), rc.text2);
      final route = switch (c['internetPath']) {
        'mobile' => t('routeMobile'),
        'internet' => t('callInternet'),
        _ => null,
      };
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
      final rtt = c['relayRttMs'];
      final latency = route != null && rtt is int && rtt > 0
          ? "${t('callRoundTrip', {'ms': rtt})} · "
          : '';
      final warn = c.warn;
      _video = c.status == 'active' && c['videoCapable'] == true
          ? widget.video ?? api.core.calls.video
          : null;
      final video = _video;
      if (video != null) {
        final cameraOn = c['cameraOn'] == true;
        final requested = cameraOn || c['cameraPending'] == true;
        final warning = c['reconnecting'] == true
            ? 'callReconnecting'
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
                      peer?.name ?? '',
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
                              if (c['audioRate'] is int)
                                Text(
                                  "   ·   ${t('callAudioRate', {'rate': (c['audioRate'] as int) ~/ 1000})}",
                                  style: grey,
                                ),
                              const SizedBox(width: 6),
                              Lucide(
                                LucideIcons.pulse,
                                size: 15,
                                color: rc.text2,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_details && stats != null)
                      Text(
                        latency + t('callStats', {...stats}),
                        style: grey.copyWith(fontSize: 12),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: ValueListenableBuilder<Uint8List?>(
                          valueListenable: video.remote,
                          builder: (_, remote, _) => Stack(
                            fit: StackFit.expand,
                            children: [
                              if (remote != null)
                                _Frame(remote, key: const ValueKey('peer')),
                              ValueListenableBuilder<Uint8List?>(
                                valueListenable: video.local,
                                builder: (_, local, _) {
                                  if (local == null) {
                                    return remote == null
                                        ? Center(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Avatar(
                                                name: peer?.name,
                                                photo: peer?.avatar,
                                                size: 112,
                                              ),
                                            ),
                                          )
                                        : const SizedBox.shrink();
                                  }
                                  if (remote == null) {
                                    return _Frame(
                                      local,
                                      key: const ValueKey('self'),
                                      source: video,
                                    );
                                  }
                                  return Align(
                                    alignment: Alignment.bottomRight,
                                    child: FractionallySizedBox(
                                      widthFactor: 0.29,
                                      heightFactor: 0.29,
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(14),
                                        child: ColoredBox(
                                          color: rc.surface2,
                                          child: _Frame(
                                            local,
                                            source: video,
                                            thumbnail: true,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              if (cameraOn)
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  child: _VideoMode(video),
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
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: gapped([
                          _round(
                            context,
                            icon: c.muted
                                ? LucideIcons.micOff
                                : LucideIcons.mic,
                            size: 26,
                            bg: c.muted ? rc.text : rc.surface2,
                            fg: c.muted ? rc.bg : rc.text,
                            label: t(c.muted ? 'callUnmute' : 'callMute'),
                            toggled: c.muted,
                            onTap: () => api.setMuted(!c.muted),
                          ),
                          _round(
                            context,
                            icon: _cameraIcon,
                            size: 26,
                            bg: requested ? rc.accent : rc.surface2,
                            fg: requested
                                ? rc.bg
                                : c['videoLevel'] == 0
                                ? rc.text2
                                : rc.text,
                            label: t(
                              requested ? 'callCameraOff' : 'callCameraOn',
                            ),
                            toggled: requested,
                            onTap: video.toggle,
                          ),
                          if (cameraOn)
                            _round(
                              context,
                              icon: LucideIcons.refreshCw,
                              size: 24,
                              bg: rc.surface2,
                              fg: rc.text,
                              label: t('callCameraSwitch'),
                              onTap: video.switchCamera,
                            ),
                          _round(
                            context,
                            icon: LucideIcons.phoneOff,
                            size: 28,
                            bg: rc.danger,
                            fg: const Color(0xFFFFFFFF),
                            label: t('callEnd'),
                            onTap: () => api.hangUp(),
                          ),
                        ], 16),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      return Semantics(
        container: true,
        scopesRoute: true,
        explicitChildNodes: true,
        namesRoute: true,
        label: peer?.name,
        child: ColoredBox(
          color: rc.bg,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, pad.top + 72, 24, pad.bottom + 56),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: gapped(
                      [
                        Avatar(
                          name: peer?.name,
                          photo: peer?.avatar,
                          size: 112,
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            peer?.name ?? '',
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
                                      ? Text(t('callReconnecting'), style: grey)
                                      : _CallClock(c, grey)
                                : Text(_status(c), style: grey),
                          ),
                        ),
                        if (route != null && c.status != 'ended')
                          Text(route, style: grey.copyWith(color: rc.accent)),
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
                              latency +
                                  t('callStats', {
                                    ...stats,
                                  }).replaceAll(RegExp(r' {2,}'), ' '),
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
                if (c.status != 'ended')
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: gapped(
                      incoming
                          ? [
                              _round(
                                context,
                                icon: LucideIcons.phoneOff,
                                size: 28,
                                bg: rc.danger,
                                fg: const Color(0xFFFFFFFF),
                                label: t('callDecline'),
                                onTap: () => api.hangUp(),
                              ),
                              _round(
                                context,
                                icon: LucideIcons.phone,
                                size: 28,
                                bg: rc.ok,
                                fg: const Color(0xFFFFFFFF),
                                label: t('callAnswer'),
                                onTap: () => api.acceptCall(),
                              ),
                            ]
                          : [
                              _round(
                                context,
                                icon: c.muted
                                    ? LucideIcons.micOff
                                    : LucideIcons.mic,
                                size: 26,
                                bg: c.muted ? rc.text : rc.surface2,
                                fg: c.muted ? rc.bg : rc.text,
                                label: t(c.muted ? 'callUnmute' : 'callMute'),
                                toggled: c.muted,
                                onTap: () => api.setMuted(!c.muted),
                              ),
                              _round(
                                context,
                                icon: LucideIcons.phoneOff,
                                size: 28,
                                bg: rc.danger,
                                fg: const Color(0xFFFFFFFF),
                                label: t('callEnd'),
                                onTap: () => api.hangUp(),
                              ),
                            ],
                      40,
                    ),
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
    if (state == null || state == AppLifecycleState.resumed) {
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

const _cameraIcon = LucideData('CallVideo', [
  7,
  2,
  6,
  13,
  12,
  2,
  2,
  0,
  15,
  10,
  1,
  22,
  6,
  1,
  22,
  18,
  1,
  15,
  14,
]);

class _VideoMode extends StatelessWidget {
  const _VideoMode(this.video);
  final CallVideo video;

  @override
  Widget build(BuildContext context) {
    final economy = video.economy;
    return Pressable(
      label: t(economy ? 'callUseAuto' : 'callUseEconomy'),
      radius: 24,
      toggled: economy,
      onTap: video.toggleEconomy,
      builder: (_, pressed) => Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: pressed ? context.rc.accent : const Color(0xDB17191E),
          borderRadius: BorderRadius.circular(24),
        ),
        child: ValueListenableBuilder<String?>(
          valueListenable: video.resolution,
          builder: (_, size, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Lucide(
                economy ? LucideIcons.batteryCharging : LucideIcons.wifi,
                color: const Color(0xFFFFFFFF),
                size: 17,
              ),
              const SizedBox(width: 7),
              Text(
                [t(economy ? 'callEconomy' : 'callAuto'), ?size].join(' · '),
                style: rs(
                  context,
                  RipploText.sub.copyWith(fontSize: 14),
                  const Color(0xFFFFFFFF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Decode at most one frame at a time without retaining private call images in
// Flutter's global image cache. Never mirror either camera.
class _Frame extends StatefulWidget {
  const _Frame(this.bytes, {super.key, this.source, this.thumbnail = false});
  final CallVideo? source;
  final bool thumbnail;
  final Uint8List bytes;

  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  ui.Image? image;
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
    if (!busy && oldWidget.bytes != widget.bytes) _decode();
  }

  Future<void> _decode() async {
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
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      final source = widget.source;
      if (source != null && source.local.value != null) {
        source.resolution.value = width == 1280 && height == 720
            ? 'HD 720p'
            : '$width × $height';
      }
      setState(() {
        image?.dispose();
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
  Widget build(BuildContext context) => RotatedBox(
    quarterTurns: turns,
    child: RawImage(image: image, fit: BoxFit.contain),
  );
}
