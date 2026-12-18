import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../data/attachment_file_cache.dart';
import '../../translations.dart';
import '../../util/document_name.dart';
import 'chat_document.dart';
import 'video_preview.dart';
import '../shared_widgets.dart';

const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);

const Map<String, String> _videoExt = {
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  '3gp': 'video/3gpp',
  'mkv': 'video/x-matroska',
  'm4v': 'video/mp4',
};

String? videoMimeForName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0) return null;
  return _videoExt[name.substring(dot + 1).toLowerCase()];
}

// Documents keep their original name and generic MIME on the wire. The
// extension is a playback hint only, never a path for the temporary file.
String? chatVideoMime(Att att) => switch (att.kind) {
  'video' => att.mime,
  'file' => videoMimeForName(documentName(att['name'])),
  _ => null,
};

class VideoBubble extends StatelessWidget {
  const VideoBubble({super.key, required this.attachment, required this.onTap});

  final Att attachment;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '${t('play')} · ${t('videoMessage')}',
    child: GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 240,
          height: 135,
          child: VideoPreview(attachment),
        ),
      ),
    ),
  );
}

// video_player handles completion by pausing and then seeking to the last
// frame. Both operations are asynchronous. A user rewind must be the last
// seek even if it arrives while that pause is still pending.
class _ChatPlayer extends VideoPlayerController {
  _ChatPlayer(super.file, this.onFailure) : super.file();

  final void Function(_ChatPlayer, String) onFailure;
  static const _commandLimit = Duration(seconds: 8);
  final _deadlines = <Timer>{};
  bool _closed = false;

  // Android may never finish a command. Discard this decoder on timeout,
  // so a late reply cannot affect the next attempt.
  Future<void> _watch(
    Future<void> task, {
    Duration limit = _commandLimit,
  }) async {
    final deadline = Timer(limit, () => onFailure(this, 'videoTimeout'));
    _deadlines.add(deadline);
    try {
      await task;
    } catch (_) {
      if (!_closed) onFailure(this, 'videoFailed');
    } finally {
      deadline.cancel();
      _deadlines.remove(deadline);
    }
  }

  @override
  Future<void> initialize() =>
      _watch(super.initialize(), limit: const Duration(seconds: 15));

  // ExoPlayer reports isPlaying=false while it buffers, even when it
  // will resume automatically. A pause must still reach the decoder.
  bool _playRequested = false;
  bool get active =>
      value.isPlaying ||
      (_playRequested && value.isBuffering && !value.isCompleted);

  @override
  Future<void> play() {
    if (_closed) return Future.value();
    _playRequested = true;
    return _watch(super.play());
  }

  Future<void>? _lastStop;

  // video_player polls every 100 ms. Do not queue more reads if Android
  // is slow. A pause or seek invalidates the previous playback position,
  // even when that read returns after the next play command.
  Future<Duration?>? _read;
  Timer? _readDeadline;

  void _cancelRead() {
    _readDeadline?.cancel();
    _readDeadline = null;
    _read = null;
  }

  @override
  Future<Duration?> get position async {
    if (_closed || _read != null || !value.isPlaying) return null;
    final read = _read = super.position;
    _readDeadline = Timer(_commandLimit, () => onFailure(this, 'videoTimeout'));
    try {
      final result = await read;
      return identical(_read, read) ? result : null;
    } catch (_) {
      if (identical(_read, read)) onFailure(this, 'videoFailed');
      return null;
    } finally {
      if (identical(_read, read)) _cancelRead();
    }
  }

  @override
  Future<void> pause() {
    _playRequested = false;
    _cancelRead();
    if (_closed) return Future.value();
    return _lastStop = _watch(super.pause());
  }

  // The decoder can report completion *during* a rewind. Its automatic
  // end seek belongs to the old position, even if the completion pause
  // resolves after the user's seek. Keep the guard up through that pause.
  bool _timelineSeek = false;

  Future<void> seekFromTimeline(Duration position) async {
    _timelineSeek = true;
    try {
      await _moveTo(position);
      await waitForStop();
    } finally {
      _timelineSeek = false;
    }
  }

  @override
  Future<void> seekTo(Duration position) {
    if (_timelineSeek && position == value.duration) return Future.value();
    return _moveTo(position);
  }

  Future<void> _moveTo(Duration position) {
    _cancelRead();
    if (_closed) return Future.value();
    return _lastStop = _watch(super.seekTo(position));
  }

  @override
  Future<void> dispose() {
    _cancelRead();
    _closed = true;
    for (final deadline in _deadlines) {
      deadline.cancel();
    }
    _deadlines.clear();
    return super.dispose();
  }

  Future<void> waitForStop() async {
    while (_lastStop != null) {
      final operation = _lastStop!;
      await operation;
      // The completion handler may have scheduled its final seek.
      if (identical(operation, _lastStop)) _lastStop = null;
    }
  }
}

/// Own the player in the viewer so scrolling or recycling a message cannot
/// interrupt playback. Only the open video needs a decoder and a cache file.
class ChatVideoViewer extends StatefulWidget {
  const ChatVideoViewer({
    super.key,
    required this.attachment,
    required this.mime,
  });

  final Att attachment;
  final String mime;

  @override
  State<ChatVideoViewer> createState() => _ChatVideoViewerState();
}

class _ChatVideoViewerState extends State<ChatVideoViewer>
    with WidgetsBindingObserver {
  bool _resumeWhenActive = false;
  _ChatPlayer? _player;
  String? _path;
  String? _error;
  Duration _retryAt = Duration.zero;
  Timer? _progressCheck;
  bool _waiting = false;

  // A completed or buffering player also reports isPlaying == false. Only
  // a deliberate pause should keep a rewind from starting playback again.
  bool _pausedByUser = false;
  double? _seekFraction;
  bool get _seeking => _seekFraction != null;
  bool get _scrubbing => _drag != null || _seeking;
  double? _drag;
  Duration? _pendingSeek;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    playbackEpoch.addListener(_locked);
    unawaited(_open());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final player = _player;
    if (player == null || !player.value.isInitialized) return;
    if (state == AppLifecycleState.resumed) {
      if (_resumeWhenActive) {
        _resumeWhenActive = false;
        unawaited(_resume(player));
      }
    } else if (player.active) {
      // Pause on loss of focus, before video_player remembers its own
      // playback state on Android's later "paused" notification.
      _resumeWhenActive = !_pausedByUser;
      unawaited(_pause(player));
    }
  }

  Future<void> _pause(_ChatPlayer player) async {
    // When already buffering, pause may not change VideoPlayerValue.
    if (!player.value.isPlaying) setState(_stopProgressCheck);
    try {
      await player.pause();
    } catch (_) {
      if (mounted && identical(_player, player)) _failed();
    }
  }

  Future<void> _resume(_ChatPlayer player) async {
    try {
      await player.waitForStop();
      if (!_scrubbing) await _playWhenActive(player);
    } catch (_) {
      if (mounted && identical(_player, player)) _failed();
    }
  }

  // Initialization and seeking can finish after the viewer loses focus.
  // Never send a play command until it is visible again.
  Future<void> _playWhenActive(_ChatPlayer player) async {
    if (!mounted ||
        !identical(_player, player) ||
        _pausedByUser ||
        player.value.isPlaying ||
        player.value.isCompleted) {
      return;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    _resumeWhenActive = state != null && state != AppLifecycleState.resumed;
    if (!_resumeWhenActive) await player.play();
  }

  void _locked() {
    if (mounted) _failed('err_media_locked');
  }

  Future<void> _open() async {
    final epoch = playbackEpoch.value;
    _ChatPlayer? opening;
    try {
      final att = widget.attachment;
      final bytes = att.kind == 'file'
          ? await ChatDocuments.read(att)
          : await api.core.readMedia(att);
      if (!mounted || epoch != playbackEpoch.value) return;
      if (bytes == null) {
        setState(() => _error = 'mediaMissing');
        return;
      }
      final path = await writeMedia(bytes, widget.mime, epoch: epoch);
      if (!mounted || epoch != playbackEpoch.value) {
        await deleteMedia(path);
        return;
      }
      _path = path;
      final player = _ChatPlayer(File(path), _playerFailed);
      opening = _player = player;
      await player.initialize();
      if (!mounted || !identical(_player, player)) return;
      if (player.value.hasError) {
        _failed();
        return;
      }
      player.addListener(_rememberPosition);
      setState(() {});
      final duration = player.value.duration;
      if (_retryAt > Duration.zero && duration > Duration.zero) {
        await _seek(
          player,
          (_retryAt.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0),
        );
      } else {
        await _playWhenActive(player);
      }
    } catch (_) {
      if (mounted &&
          epoch == playbackEpoch.value &&
          identical(_player, opening)) {
        _failed();
      }
    }
  }

  void _rememberPosition() {
    final player = _player;
    if (player == null) return;
    if (player.value.hasError) {
      _playerFailed(player, 'videoFailed');
      return;
    }
    if (!_scrubbing && player.value.isInitialized) {
      if (_retryAt != player.value.position) _waiting = false;
      _retryAt = player.value.position;
    }
    if (!player.active || player.value.isCompleted) {
      _stopProgressCheck();
    } else if (_progressCheck == null) {
      _checkProgress(player);
    }
  }

  // A successful play/position call alone does not mean the clip is
  // advancing. Sample the existing position, without extra platform calls.
  void _checkProgress(_ChatPlayer player) {
    var last = player.value.position;
    var stalledSeconds = 0;
    _progressCheck = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted ||
          !identical(_player, player) ||
          !player.active ||
          player.value.isCompleted) {
        _stopProgressCheck();
        return;
      }
      final current = player.value.position;
      if (_scrubbing || current != last) {
        last = current;
        stalledSeconds = 0;
        if (_waiting) setState(() => _waiting = false);
        return;
      }
      stalledSeconds++;
      if (stalledSeconds == 2) {
        setState(() => _waiting = true);
      } else if (stalledSeconds >= _ChatPlayer._commandLimit.inSeconds) {
        _playerFailed(player, 'videoTimeout');
      }
    });
  }

  void _stopProgressCheck() {
    _progressCheck?.cancel();
    _progressCheck = null;
    _waiting = false;
  }

  void _playerFailed(_ChatPlayer player, String key) {
    if (mounted && identical(_player, player)) _failed(key);
  }

  void _failed([String key = 'videoFailed']) {
    setState(() {
      _error = key;
      _drag = _seekFraction = null;
      _pendingSeek = null;
      _resumeWhenActive = false;
    });
    unawaited(_release());
  }

  void _retry({bool fromStart = false}) {
    if (_error == null) return;
    // Some local videos play normally but cannot seek. Starting a fresh
    // decoder at zero avoids issuing the same failing seek (even to zero).
    if (fromStart) {
      _retryAt = Duration.zero;
      _pausedByUser = false;
    }
    setState(() => _error = null);
    unawaited(_open());
  }

  Future<void> _toggle(_ChatPlayer player) async {
    if (_scrubbing && !player.value.isPlaying) {
      setState(() => _pausedByUser = !_pausedByUser);
      return;
    }
    _pausedByUser = player.active;
    try {
      if (_pausedByUser) {
        await _pause(player);
      } else {
        await player.waitForStop();
        if (!mounted || !identical(_player, player) || _scrubbing) return;
        // The plugin implicitly seeks to zero on replay. Use the same
        // foreground and cancellation checks as a rewind from the slider.
        if (player.value.isCompleted ||
            player.value.position == player.value.duration) {
          await _seek(player, 0);
        } else {
          await _playWhenActive(player);
        }
      }
    } catch (_) {
      if (mounted && identical(_player, player)) _failed();
    }
  }

  Future<void> _hold(_ChatPlayer player, double fraction) async {
    setState(() => _drag = fraction);
    if (player.active) await _pause(player);
  }

  Future<void> _seek(_ChatPlayer player, double fraction) async {
    final duration = player.value.duration;
    _retryAt = duration * fraction;
    _pendingSeek = _retryAt;
    final busy = _seeking;
    setState(() {
      _drag = null;
      _seekFraction = fraction;
    });
    if (busy) return;
    try {
      // Only one platform seek at a time. While it runs, a newer gesture
      // replaces any intermediate target, and only the final one may play.
      while (mounted && identical(_player, player) && _pendingSeek != null) {
        if (player.active) await _pause(player);
        await player.waitForStop();
        if (!mounted || !identical(_player, player)) return;
        final target = _pendingSeek!;
        _pendingSeek = null;
        await player.seekFromTimeline(target);
        if (!mounted || !identical(_player, player)) return;
        if (_pendingSeek == null && _drag == null && target < duration) {
          await _playWhenActive(player);
        }
      }
    } catch (_) {
      if (mounted && identical(_player, player)) _failed();
    } finally {
      if (mounted && identical(_player, player)) {
        setState(() => _seekFraction = null);
      }
    }
  }

  String _timestamp(Duration position, Duration duration) =>
      '${videoTime(position.inSeconds)} / ${videoTime(duration.inSeconds)}';

  Widget _timeline(_ChatPlayer player, VideoPlayerValue value) {
    final fraction =
        _drag ??
        _seekFraction ??
        (value.position.inMicroseconds / value.duration.inMicroseconds).clamp(
          0.0,
          1.0,
        );
    String timestamp(double v) =>
        _timestamp(value.duration * v, value.duration);
    final label = timestamp(fraction);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!value.isPlaying || _scrubbing)
          IgnorePointer(child: VideoOverlayLabel(label)),
        SizedBox(
          height: 48,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            ),
            child: Slider(
              padding: EdgeInsets.zero,
              activeColor: context.rc.accent,
              inactiveColor: const Color(0x80FFFFFF),
              value: fraction,
              label: label,
              semanticFormatterCallback: timestamp,
              showValueIndicator: ShowValueIndicator.never,
              onChangeStart: (v) => unawaited(_hold(player, v)),
              onChanged: (v) => setState(() => _drag = v),
              onChangeEnd: (v) => unawaited(_seek(player, v)),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _release() async {
    _stopProgressCheck();
    final player = _player;
    final path = _path;
    _player = null;
    _path = null;
    player?.removeListener(_rememberPosition);
    // A decoder that never answers dispose must not retain a decrypted file.
    final cleanup = deleteMedia(path);
    try {
      await player?.dispose();
    } catch (_) {
      // A failed native player may already be gone.
    } finally {
      await cleanup;
    }
  }

  @override
  void dispose() {
    playbackEpoch.removeListener(_locked);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_release());
    super.dispose();
  }

  Widget _message(String key) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            t(key),
            textAlign: TextAlign.center,
            style: rs(context, RipploText.body, _white),
          ),
          if (key != 'mediaMissing') ...[
            const SizedBox(height: 16),
            IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RBtn(
                    icon: LucideIcons.refreshCw,
                    text: _retryAt.inSeconds > 0
                        ? t('videoRetryAt', {
                            'time': videoTime(_retryAt.inSeconds),
                          })
                        : t('retry'),
                    onTap: _retry,
                  ),
                  if (_retryAt > Duration.zero) ...[
                    const SizedBox(height: 12),
                    RBtn(
                      kind: RBtnKind.ghost,
                      icon: LucideIcons.play,
                      text: t('videoFromStart'),
                      onTap: () => _retry(fromStart: true),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return ColoredBox(
      color: _black,
      child: _error != null
          ? _message(_error!)
          : player == null
          ? const Center(child: CircularProgressIndicator())
          : ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: player,
              child: VideoPlayer(player),
              builder: (context, value, video) {
                if (value.hasError) return _message('videoFailed');
                if (!value.isInitialized) {
                  return const Center(child: CircularProgressIndicator());
                }
                final playing = _scrubbing ? !_pausedByUser : player.active;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Semantics(
                      button: true,
                      label: t(playing ? 'pause' : 'play'),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggle(player),
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: value.aspectRatio,
                            child: video,
                          ),
                        ),
                      ),
                    ),
                    if (!playing || _waiting)
                      IgnorePointer(
                        child: Center(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Color(0x99000000),
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: playing
                                  ? SizedBox.square(
                                      dimension: 32,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 3,
                                        color: context.rc.accent,
                                      ),
                                    )
                                  : const Lucide(
                                      LucideIcons.play,
                                      size: 32,
                                      color: _white,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    if (value.duration > Duration.zero)
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 0,
                        child: SafeArea(
                          top: false,
                          child: _timeline(player, value),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
