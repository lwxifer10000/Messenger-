import '../../core/app_instances.dart' as api;
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/direct_document.dart' show documentChannel;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;

part 'signal_composer_paths.dart';

enum ComposerIcon {
  buzz,
  emoji,
  camera,
  mic,
  plus,
  gallery,
  file,
  location,
  send,
}

class ComposerGlyph extends StatelessWidget {
  const ComposerGlyph(this.icon, this.color, {super.key, this.size = 26});
  final ComposerIcon icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GlyphPainter(icon, color));
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.icon, this.color);
  final ComposerIcon icon;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..color = color;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    if (icon == ComposerIcon.buzz) {
      canvas.drawPath(
        Path()
          ..moveTo(13.5, 2)
          ..lineTo(6.7, 13)
          ..lineTo(11.4, 13)
          ..lineTo(10.4, 22)
          ..lineTo(17.4, 10.7)
          ..lineTo(12.7, 10.7)
          ..close(),
        brush,
      );
      brush
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..strokeCap = StrokeCap.round;
      for (final sign in [-1, 1]) {
        for (final distance in [7.0, 10.0]) {
          final x = 12 + sign * distance, dy = distance == 7 ? 2.5 : 4.7;
          canvas.drawPath(
            Path()
              ..moveTo(x, 12 - dy)
              ..quadraticBezierTo(x + 2 * sign, 12, x, 12 + dy),
            brush,
          );
        }
      }
      canvas.restore();
      return;
    }
    for (final path in _paths[icon]!) {
      canvas.drawPath(path, brush);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.icon != icon || old.color != color;
}

Color composerAccent(RipploColors c) => c.action;

class ComposerButton extends StatelessWidget {
  const ComposerButton(
    this.icon,
    this.label,
    this.tap, {
    super.key,
    this.hold,
    this.circle = false,
  });
  final ComposerIcon icon;
  final String label;
  final VoidCallback tap;
  final VoidCallback? hold;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final color = circle
        ? onAccentFor(composerAccent(c))
        : (c.light ? c.text : const Color(0xffe6e7ed));
    return GestureDetector(
      onLongPress: hold,
      child: Pressable(
        label: label,
        radius: 22,
        onTap: tap,
        builder: (_, pressed) => AnimatedContainer(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          width: 48,
          height: 48,
          alignment: Alignment.center,
          child: Container(
            width: circle ? 44 : 40,
            height: circle ? 44 : 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: circle
                  ? composerAccent(c)
                  : pressed
                  ? color.withValues(alpha: .12)
                  : null,
              shape: BoxShape.circle,
            ),
            child: Opacity(
              opacity: pressed ? 0.7 : 1,
              child: ComposerGlyph(icon, color),
            ),
          ),
        ),
      ),
    );
  }
}

class ComposerPanel extends StatefulWidget {
  const ComposerPanel({
    super.key,
    required this.gallery,
    required this.file,
    required this.location,
    required this.video,
    required this.recent,
    required this.slots,
    this.tiny,
    required this.height,
  });
  final VoidCallback gallery, file, location, video;
  final VoidCallback? tiny;
  final int slots;
  final ValueChanged<List<({int id, bool video})>> recent;
  final double height;

  @override
  State<ComposerPanel> createState() => _ComposerPanelState();
}

typedef _Photo = ({int id, bool video, int duration});

class _ComposerPanelState extends State<ComposerPanel>
    with WidgetsBindingObserver {
  List<_Photo> items = [];
  final selected = <_Photo>[];
  void toggle(_Photo photo) {
    if (!selected.contains(photo) && selected.length >= widget.slots) {
      toast(t('fileLimit'));
      return;
    }
    setState(() {
      if (!selected.remove(photo)) selected.add(photo);
    });
  }

  void add(List<_Photo> photos) =>
      widget.recent([for (final p in photos) (id: p.id, video: p.video)]);

  bool access = false, partial = false, loading = true, requesting = false;
  int revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      revision++;
      setState(() {
        items = [];
        selected.clear();
        loading = true;
      });
    } else if (state == AppLifecycleState.resumed && !requesting) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final current = ++revision;
    selected.clear();
    if (!api.state.settings.fullGallery) {
      setState(() {
        items = [];
        loading = false;
      });
      return;
    }
    Map? raw;
    try {
      raw = await documentChannel.invokeMapMethod<Object?, Object?>(
        'recentMedia',
      );
    } on Object {
      // The system picker stays available even if thumbnail access fails.
    }
    if (!mounted || current != revision) return;
    final values = raw?['items'];
    setState(() {
      access = raw?['access'] == true;
      partial = raw?['partial'] == true;
      items = [
        if (access && values is List)
          for (final v in values.take(24))
            if (v is Map && v['id'] is int && v['id'] > 0)
              (
                id: v['id'] as int,
                video: v['video'] == true,
                duration: v['duration'] is int ? v['duration'] as int : 0,
              ),
      ];
      loading = false;
    });
  }

  Future<void> _grant() async {
    if (requesting) return;
    requesting = true;
    try {
      final granted = await documentChannel.invokeMethod<bool>('requestMedia');
      if (granted != true && mounted) toast(t('recentDenied'));
    } on Object {
      if (mounted) toast(t('recentDenied'));
    } finally {
      requesting = false;
      if (mounted) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final bg = c.surface2;
    final fg = c.actionText;
    final textSize = MediaQuery.textScalerOf(context).scale(14);
    final compact = widget.height < 185;
    final sz = compact ? 42.0 : 56.0;
    final strip = math.max(
      0.0,
      widget.height - sz - math.min(textSize * 1.35, 38) - (compact ? 14 : 32),
    );
    final entries = [
      (ComposerIcon.gallery, 'attach', widget.gallery),
      (ComposerIcon.file, 'documentPick', widget.file),
      (ComposerIcon.location, 'location', widget.location),
    ];
    Widget action(ComposerIcon icon, String label, VoidCallback run) =>
        Expanded(
          child: Pressable(
            onTap: run,
            label: t(label),
            radius: 16,
            builder: (context, pressed) => ExcludeSemantics(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: sz,
                    height: sz,
                    alignment: Alignment.center,
                    decoration: c.control(
                      pressed ? c.accentSoft : bg,
                      radius: kRadiusButton,
                    ),
                    child: ComposerGlyph(icon, fg, size: compact ? 22 : 24),
                  ),
                  SizedBox(height: compact ? 4 : 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: SizedBox(
                      height: math.min(textSize * 1.35, 38),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          t(label),
                          maxLines: 1,
                          style: rs(context, RipploText.bodyMedium),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    final extras = <({String label, LucideData icon, VoidCallback run})>[
      if (api.state.settings.fullGallery && (!access || partial))
        (label: 'showRecent', icon: LucideIcons.picture, run: _grant),
      (label: 'galleryVideo', icon: LucideIcons.play, run: widget.video),
      if (widget.tiny != null)
        (label: 'meshPhoto', icon: LucideIcons.radioTower, run: widget.tiny!),
    ];
    Widget shortcut(int i) {
      final item = extras[i];
      return Pressable(
        label: t(item.label),
        onTap: item.run,
        radius: 12,
        builder: (context, down) => AnimatedContainer(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          width: strip.clamp(105, 166).toDouble(),
          padding: const EdgeInsets.all(6),
          decoration: c.control(
            down ? Color.lerp(bg, c.text, .10)! : bg,
            radius: kRadiusButton,
          ),
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Lucide(item.icon, color: fg, size: 24),
                  const SizedBox(height: 7),
                  SizedBox(
                    width: 126,
                    child: Text(
                      t(item.label),
                      textAlign: TextAlign.center,
                      style: rs(context, RipploText.bodyMedium),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: widget.height,
      child: Column(
        children: [
          if (strip > 28)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: compact ? 6 : 16),
                child: loading
                    ? const Center(
                        child: RSpin(child: Lucide(LucideIcons.refreshCw)),
                      )
                    : ListView.separated(
                        key: const ValueKey('composer-recent'),
                        scrollDirection: Axis.horizontal,
                        scrollCacheExtent: const ScrollCacheExtent.pixels(100),
                        itemCount:
                            items.length +
                            (selected.isEmpty ? extras.length : 0),
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          if (index >= items.length) {
                            return shortcut(index - items.length);
                          }
                          final it = items[index];
                          return AspectRatio(
                            aspectRatio: 1,
                            child: _RecentTile(
                              it,
                              () => selected.isEmpty ? add([it]) : toggle(it),
                              () => toggle(it),
                              selected.indexOf(it) + 1,
                              key: ValueKey((revision, it)),
                            ),
                          );
                        },
                      ),
              ),
            )
          else
            const Spacer(),
          if (selected.isNotEmpty)
            RSheetActions(
              children: [
                RBtn(
                  text: t('cancel'),
                  kind: RBtnKind.ghost,
                  onTap: () => setState(selected.clear),
                ),
                RBtn(
                  text: '${t("done")} (${selected.length})',
                  onTap: () => add(selected),
                ),
              ],
            )
          else
            Row(
              children: [
                for (final (icon, label, run) in entries)
                  action(icon, label, run),
              ],
            ),
          SizedBox(height: compact ? 4 : 6),
        ],
      ),
    );
  }
}

class _RecentTile extends StatefulWidget {
  const _RecentTile(this.item, this.pick, this.toggle, this.order, {super.key});
  final _Photo item;
  final VoidCallback pick, toggle;
  final int order;
  @override
  State<_RecentTile> createState() => _RecentTileState();
}

class _RecentTileState extends State<_RecentTile> {
  late final Future<Uint8List?> frame = documentChannel.invokeMethod<Uint8List>(
    'recentThumbnail',
    {'id': widget.item.id, 'video': widget.item.video},
  );
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final sec = math.max(0, item.duration ~/ 1000);
    final duration = '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
    return Pressable(
      onLongPress: widget.toggle,
      onTap: widget.pick,
      label: item.video ? '${t("galleryVideo")} $duration' : t('recentPhoto'),
      builder: (context, pressed) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: context.rc.surface2),
            FutureBuilder<Uint8List?>(
              future: frame,
              builder: (context, snap) {
                final bytes = snap.data;
                if (bytes == null) {
                  return const Center(child: Lucide(LucideIcons.picture));
                }
                return Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) =>
                      const Center(child: Lucide(LucideIcons.picture)),
                );
              },
            ),
            Positioned(
              top: 0,
              right: 0,
              child: Semantics(
                button: true,
                selected: widget.order > 0,
                label: t('msgSelect'),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.toggle,
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: AnimatedContainer(
                        duration: motion(context, kMotion),
                        width: 25,
                        height: 25,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.order > 0
                              ? context.rc.action
                              : const Color(0x66000000),
                          border: Border.all(
                            width: 1.6,
                            color: const Color(0xffffffff),
                          ),
                        ),
                        child: widget.order > 0
                            ? Text(
                                '${widget.order}',
                                style: TextStyle(
                                  color: context.rc.onAction,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (item.video)
              Positioned(
                left: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x9a000000),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      const Lucide(
                        LucideIcons.play,
                        color: Color(0xffffffff),
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        duration,
                        style: const TextStyle(
                          color: Color(0xffffffff),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (pressed) const ColoredBox(color: Color(0x33000000)),
          ],
        ),
      ),
    );
  }
}
