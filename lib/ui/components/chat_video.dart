import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../data/attachment_file_cache.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);

class VideoBubble extends StatelessWidget {
  const VideoBubble({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '${t('play')} · ${t('videoMessage')}',
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        width: 240,
        height: 135,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _black,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Lucide(LucideIcons.play, size: 22, color: _white),
      ),
    ),
  );
}

/// Own the player in the viewer so scrolling or recycling a message cannot
/// interrupt playback. Only the open video needs a decoder and a cache file.
class ChatVideoViewer extends StatefulWidget {
  const ChatVideoViewer({super.key, required this.attachment});

  final Att attachment;

  @override
  State<ChatVideoViewer> createState() => _ChatVideoViewerState();
}

class _ChatVideoViewerState extends State<ChatVideoViewer> {
  VideoPlayerController? _player;
  String? _path;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final att = widget.attachment;
      final bytes = await api.core.readMedia(att);
      if (!mounted) return;
      if (bytes == null) {
        setState(() => _error = 'mediaMissing');
        return;
      }
      final path = await writeMedia(bytes, att.mime);
      if (!mounted) {
        await deleteMedia(path);
        return;
      }
      _path = path;
      final player = _player = VideoPlayerController.file(File(path));
      await player.initialize();
      if (!mounted) return;
      setState(() {});
      await player.play();
    } catch (_) {
      if (mounted) _failed();
    }
  }

  void _failed() {
    setState(() => _error = 'videoFailed');
    unawaited(_release());
  }

  Future<void> _toggle(VideoPlayerController player) async {
    try {
      if (player.value.isPlaying) {
        await player.pause();
      } else {
        await player.play();
      }
    } catch (_) {
      if (mounted) _failed();
    }
  }

  Future<void> _release() async {
    final player = _player;
    final path = _path;
    _player = null;
    _path = null;
    try {
      await player?.dispose();
    } catch (_) {
      // A platform error must not leave the decrypted attachment behind.
    } finally {
      await deleteMedia(path);
    }
  }

  @override
  void dispose() {
    unawaited(_release());
    super.dispose();
  }

  Widget _message(String key) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        t(key),
        textAlign: TextAlign.center,
        style: const TextStyle(color: _white),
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
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Semantics(
                      button: true,
                      label: t(value.isPlaying ? 'pause' : 'play'),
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
                    if (!value.isPlaying)
                      const IgnorePointer(
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color(0x99000000),
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Lucide(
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
                          child: VideoProgressIndicator(
                            player,
                            allowScrubbing: true,
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            colors: VideoProgressColors(
                              playedColor: context.rc.accent,
                              bufferedColor: const Color(0x80FFFFFF),
                              backgroundColor: const Color(0x55FFFFFF),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
