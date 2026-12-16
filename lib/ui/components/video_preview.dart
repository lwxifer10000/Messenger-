import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../util/document_name.dart';
import '../shared_widgets.dart';
import 'chat_document.dart';

typedef _Frame = ({Uint8List jpeg, int seconds});

String videoTime(int seconds) {
  String two(int v) => v.toString().padLeft(2, '0');
  final hours = seconds ~/ 3600;
  final minutes = seconds ~/ 60 % 60;
  return '${hours == 0 ? minutes : '$hours:${two(minutes)}'}:${two(seconds % 60)}';
}

// Cache small results only. Keeping an Att itself as a map key would retain
// its entire conversation, and two peers may supply the same attachment ID.
class _Previews {
  static const channel = MethodChannel('messenger/videoPreview');
  static final _keys = Expando<Object>();
  static final _frames = <Object, _Frame>{};
  static Future<void>? _tail;
  static int _inFlight = 0;
  static const _limit = Duration(seconds: 6);

  // A timeout detaches the caller, but Android may still retain the bytes.
  // Allow one replacement without queuing a whole gallery behind a hung codec.
  static Future<_Frame?> _extract(Att att, bool Function() visible) async {
    if (_inFlight >= 2) return null;
    _inFlight++;
    try {
      final bytes = att.kind == 'file'
          ? await ChatDocuments.read(att)
          : att.bytes ?? await api.core.readMedia(att);
      if (!visible() ||
          bytes == null ||
          bytes.isEmpty ||
          bytes.length > api.maxFile) {
        return null;
      }
      final data = await channel.invokeMapMethod<String, Object?>(
        'extract',
        bytes,
      );
      final jpeg = data?['frame'];
      final duration = data?['durationMs'];
      if (jpeg is! Uint8List || jpeg.isEmpty || jpeg.length > 512 * 1024) {
        return null;
      }
      return (
        jpeg: jpeg,
        seconds: duration is int && duration > 0 ? duration ~/ 1000 : 0,
      );
    } finally {
      _inFlight--;
    }
  }

  // Serialize decryption as well as native decoding. A fast scroll should
  // skip queued requests that have already left the screen.
  static void request(
    Att att,
    bool Function() visible,
    void Function(_Frame?) done,
  ) {
    final key = _keys[att] ??= Object();
    final job = (_tail ?? Future<void>.value()).then((_) async {
      if (!visible()) return;
      final hit = _frames.remove(key);
      if (hit != null) {
        _frames[key] = hit;
        done(hit);
        return;
      }
      _Frame? frame;
      var expired = false;
      try {
        frame = await _extract(
          att,
          () => !expired && visible(),
        ).timeout(_limit);
      } catch (_) {
        // A missing codec or preview must never prevent manual playback.
      } finally {
        expired = true;
      }
      if (frame == null) return;
      _frames[key] = frame;
      if (_frames.length > 16) {
        final old = _frames.remove(_frames.keys.first);
        if (old != null) unawaited(MemoryImage(old.jpeg).evict());
      }
      if (visible()) done(frame);
    });
    _tail = job;
    unawaited(
      job.whenComplete(() {
        if (identical(_tail, job)) _tail = null;
      }),
    );
  }
}

/// Both media lists are eager scroll views. Only request frames whose tiles
/// intersect the viewport after layout, once scrolling has stopped.
class VideoPreview extends StatefulWidget {
  VideoPreview(this.attachment, {this.compact = false})
    : super(key: ObjectKey(attachment));

  final Att attachment;
  final bool compact;

  @override
  State<VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<VideoPreview> {
  ScrollableState? _scroll;
  ScrollPosition? _position;
  bool _scheduled = false;
  bool _visible = false;
  bool _current = true;
  int _revision = 0;
  _Frame? _frame;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context); // Recheck the new viewport on rotation.
    _current = ModalRoute.isCurrentOf(context) ?? true;
    _scroll = Scrollable.maybeOf(context);
    final position = _scroll?.position;
    if (position != _position) {
      _detach();
      _position = position;
      position?.addListener(_schedule);
      position?.isScrollingNotifier.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void didUpdateWidget(VideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  void _detach() {
    _position?.removeListener(_schedule);
    _position?.isScrollingNotifier.removeListener(_schedule);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || _position?.isScrollingNotifier.value == true) return;
      final tile = context.findRenderObject() as RenderBox?;
      final viewport = _scroll?.context.findRenderObject() as RenderBox?;
      final show =
          _current &&
          tile != null &&
          tile.attached &&
          tile.hasSize &&
          (viewport == null ||
              (tile.localToGlobal(Offset.zero, ancestor: viewport) & tile.size)
                  .overlaps(Offset.zero & viewport.size));
      if (_visible == show) return;
      _visible = show;
      final revision = ++_revision;
      if (!show) {
        if (_frame != null) setState(() => _frame = null);
        return;
      }
      _Previews.request(
        widget.attachment,
        () => mounted && revision == _revision,
        (frame) {
          if (frame != null) setState(() => _frame = frame);
        },
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final att = widget.attachment;
    final frame = _frame;
    final seconds = frame?.seconds ?? 0;
    final label = att.kind == 'file'
        ? documentName(att['name'])
        : seconds > 0
        ? videoTime(seconds)
        : att.size > 0
        ? fileSizeLabel(att.size)
        : '';
    final inset = widget.compact ? 6.0 : 9.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: context.rc.surface2),
        if (frame != null)
          Image.memory(
            frame.jpeg,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0x05000000), Color(0x99000000)],
              stops: [0, .55, 1],
            ),
          ),
        ),
        Center(
          child: Container(
            width: widget.compact ? 36 : 46,
            height: widget.compact ? 36 : 46,
            decoration: const BoxDecoration(
              color: Color(0x99000000),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Lucide(
              LucideIcons.play,
              size: widget.compact ? 18 : 23,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
        if (label.isNotEmpty)
          Positioned(
            left: inset,
            right: inset,
            bottom: inset,
            child: Align(
              alignment: widget.compact
                  ? Alignment.center
                  : Alignment.centerRight,
              child: VideoOverlayLabel(label),
            ),
          ),
      ],
    );
  }
}

/// Shared by the chat preview and the paused fullscreen viewer.
class VideoOverlayLabel extends StatelessWidget {
  const VideoOverlayLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: rs(
        context,
        RipploText.sub.copyWith(fontSize: 12),
        const Color(0xFFFFFFFF),
      ),
    ),
  );
}
