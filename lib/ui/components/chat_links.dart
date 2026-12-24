import 'dart:async';
import '../../core/app_instances.dart' as api;
import 'privacy_prompt.dart';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/attachment_file_cache.dart' show playbackEpoch;
import '../../services/chat_links.dart';
import '../../services/link_guard.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;

const _player = MethodChannel('messenger/player');

// A short link may resolve several seconds after the tap. Only the latest
// tap in the visible chat is allowed to open a native player.
VoidCallback? _cancelPendingLink;

Future<bool> _allowDestination(
  BuildContext context,
  ChatLink link, {
  bool automatic = false,
}) async {
  if (!webAddress(link.uri)) return false;
  final warnings = inspectChatLink(link.uri);
  final maximum = api.state.settings.maximum;
  if (warnings.isEmpty && !maximum) return true;
  if (automatic) return false;
  return confirmPrivacy(
    context,
    maximum ? 'guardExternal' : 'guardCheck',
    details: [link.uri.host, for (final warning in warnings) t(warning.label)],
  );
}

Future<void> openChatLink(
  BuildContext context,
  ChatLink link, {
  LinkReader Function() createReader = LinkReader.new,
}) async {
  _cancelPendingLink?.call();
  if (!await _allowDestination(context, link) || !context.mounted) return;
  // Playback requires a deliberate tap. The separate preview preference
  // still gates thumbnail requests. Destination checks above apply to both.
  _cancelPendingLink?.call();
  LinkReader? reader;
  AppLifecycleListener? lifecycle;
  var cancelled = false;
  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _cancelPendingLink = null;
    reader?.close();
    reader = null;
  }

  try {
    if (!link.video) {
      if (!await launchUrl(link.uri, mode: LaunchMode.externalApplication)) {
        throw const FormatException();
      }
      return;
    }
    var id = link.id;
    if (id == null) {
      final resolver = createReader();
      reader = resolver;
      _cancelPendingLink = cancel;
      lifecycle = AppLifecycleListener(onHide: cancel);
      playbackEpoch.addListener(cancel);
      id = await resolver
          .resolveTikTok(link)
          .timeout(const Duration(seconds: 10));
      if (cancelled ||
          !context.mounted ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
    }
    if (id == null ||
        await _player.invokeMethod<bool>('play', {
              'id': id,
              'ro': locale.value == 'ro',
              'provider': link.provider,
              'close': t('back'),
              'page': t('playerPage'),
            }) !=
            true) {
      throw const FormatException();
    }
  } catch (_) {
    if (!cancelled &&
        context.mounted &&
        ModalRoute.isCurrentOf(context) != false) {
      toast(t(link.video ? 'videoFailed' : 'linkFailed'));
    }
  } finally {
    if (lifecycle != null) {
      lifecycle.dispose();
      playbackEpoch.removeListener(cancel);
      if (!cancelled) cancel();
    }
  }
}

class LinkedMessage extends StatefulWidget {
  const LinkedMessage(
    this.text,
    this.fg, {
    super.key,
    this.autoVideo = false,
    this.pool,
  });
  final bool autoVideo;
  final VideoPreviewPool? pool;
  final String text;
  final Color fg;
  @override
  State<LinkedMessage> createState() => _LinkedMessageState();
}

class _LinkedMessageState extends State<LinkedMessage> {
  late List<({int start, int end, ChatLink link})> matches;
  final taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(LinkedMessage old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _parse();
  }

  void _clear() {
    for (final tap in taps) {
      tap.dispose();
    }
    taps.clear();
  }

  void _parse() {
    _clear();
    matches = ChatLink.scan(widget.text).take(16).toList();
    for (final hit in matches) {
      taps.add(
        TapGestureRecognizer()
          ..onTap = () => unawaited(openChatLink(context, hit.link)),
      );
    }
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parts = <InlineSpan>[];
    final unique = <Uri, ChatLink>{};
    var i = 0;
    for (final (index, hit) in matches.indexed) {
      if (hit.start > i) {
        parts.add(TextSpan(text: widget.text.substring(i, hit.start)));
      }
      unique[hit.link.uri] = hit.link;
      parts.add(
        TextSpan(
          text: widget.text.substring(hit.start, hit.end),
          recognizer: taps[index],
          style: TextStyle(
            color: widget.fg,
            decoration: TextDecoration.underline,
            decorationColor: widget.fg,
          ),
        ),
      );
      i = hit.end;
    }
    if (i < widget.text.length) {
      parts.add(TextSpan(text: widget.text.substring(i)));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text.rich(
          TextSpan(children: parts),
          style: rs(context, RipploText.chatBody, widget.fg),
        ),
        for (final link in unique.values.take(3))
          _LinkCard(
            link,
            widget.autoVideo && link.supportsVideoPreview,
            widget.pool,
            key: ValueKey((link.uri, widget.autoVideo)),
          ),
      ],
    );
  }
}

class _LinkCard extends StatefulWidget {
  const _LinkCard(this.link, this.auto, this.pool, {super.key});
  final bool auto;
  final VideoPreviewPool? pool;
  final ChatLink link;
  @override
  State<_LinkCard> createState() => _LinkCardState();
}

class _LinkCardState extends State<_LinkCard> {
  LinkReader? active;
  LinkDetails? info;
  Uint8List? cover;
  bool opening = false;

  bool loading = false;
  Timer? _timer;
  ScrollPosition? _position;
  bool _requested = false;
  AppLifecycleListener? _lifecycle;
  bool _current = false;
  Size _screen = Size.zero;

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        _current &&
        (state == null || state == AppLifecycleState.resumed);
  }

  bool get _visible {
    if (!_foreground) return false;
    final tile = context.findRenderObject() as RenderBox?;
    if (tile == null || !tile.attached || !tile.hasSize) return false;
    final bounds = tile.localToGlobal(Offset.zero) & tile.size;
    return bounds.overlaps(Offset.zero & _screen);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.auto) return;
    _current =
        ModalRoute.isCurrentOf(context) != false &&
        TickerMode.valuesOf(context).enabled;
    _screen = MediaQuery.sizeOf(context);
    _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _schedule());
    _position?.removeListener(_schedule);
    _position = Scrollable.maybeOf(context)?.position;
    if (!_requested) _position?.addListener(_schedule);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (_requested || !_foreground) return;
    _timer = Timer(const Duration(milliseconds: 220), () {
      if (_requested || info != null || !_visible) return;
      unawaited(_load(automatic: true));
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _timer?.cancel();
    _position?.removeListener(_schedule);
    active?.close();
    super.dispose();
  }

  bool previewFailed = false;

  Future<void> _load({bool automatic = false}) async {
    if (loading) return;
    final target = widget.link;
    final epoch = playbackEpoch.value;
    final maximum = api.state.settings.maximum;
    final asked = api.state.settings.askVideo;
    bool permitted() =>
        mounted &&
        widget.link.uri == target.uri &&
        playbackEpoch.value == epoch &&
        (!api.state.settings.maximum || maximum) &&
        (!api.state.settings.askVideo || asked) &&
        (!automatic ||
            (widget.auto &&
                !api.state.settings.maximum &&
                !api.state.settings.askVideo));
    bool canStart() => permitted() && (!automatic || _visible);
    if (!await _allowDestination(context, target, automatic: automatic) ||
        !mounted ||
        widget.link.uri != target.uri ||
        loading) {
      return;
    }
    if (widget.link.video && api.state.settings.askVideo) {
      if (automatic ||
          !await confirmPrivacy(context, 'videoNotice') ||
          !mounted) {
        return;
      }
    }
    if (!canStart() || loading) return;
    _requested = true;
    _position?.removeListener(_schedule);
    _timer?.cancel();
    setState(() {
      loading = true;
      previewFailed = false;
    });
    try {
      final (result, bytes) = widget.link.supportsVideoPreview
          ? await (widget.pool ?? VideoPreviewPool.shared).load(
              target,
              canStart: canStart,
            )
          : await (active = LinkReader())
                .preview(widget.link)
                .timeout(const Duration(seconds: 12));
      if (!permitted() || automatic && !_visible) return;
      if (result.title.isNotEmpty || result.description.isNotEmpty) {
        info = result;
      }
      if (bytes != null) {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        try {
          final image = await ui.ImageDescriptor.encoded(buffer);
          try {
            if (image.width > 0 &&
                image.height > 0 &&
                image.width <= 4096 &&
                image.height <= 4096 &&
                image.width * image.height <= 10000000) {
              cover = bytes;
            }
          } finally {
            image.dispose();
          }
        } finally {
          buffer.dispose();
        }
      }
      if (cover == null &&
          (target.video || result.image != null || bytes != null)) {
        throw const FormatException('missing poster');
      }
      info = result;
    } catch (_) {
      if (target.supportsVideoPreview) {
        (widget.pool ?? VideoPreviewPool.shared).discard(target);
      }
      if (mounted && !automatic) previewFailed = true;
    } finally {
      active?.close();
      active = null;
      if (mounted) {
        setState(() => loading = false);
        // A queued card can become hidden before a worker becomes free.
        // Re-arm only interrupted previews, never retry a provider error in a loop.
        if (automatic &&
            info == null &&
            cover == null &&
            !_visible &&
            permitted()) {
          _requested = false;
          _position?.addListener(_schedule);
          _schedule();
        }
      }
    }
  }

  Future<void> _open() async {
    if (opening) return;
    setState(() => opening = true);
    try {
      await openChatLink(context, widget.link);
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final link = widget.link;
    final title = info?.title.isNotEmpty == true ? info!.title : link.title;
    final tint = switch (link.provider) {
      'youtube' => const Color(0xffe8344b),
      'tiktok' => const Color(0xff17191f),
      _ => c.accent,
    };
    return Container(
      width: 268,
      margin: const EdgeInsets.only(top: 7, bottom: 3),
      clipBehavior: Clip.antiAlias,
      decoration: c.panel(radius: kRadiusField),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pressable(
            label: link.video ? '${t("play")} · $title' : link.host,
            onTap: _open,
            builder: (_, down) => ColoredBox(
              color: down ? c.surface2 : c.surface,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (cover case final bytes?)
                    SizedBox(
                      height: link.provider == 'tiktok' ? 210 : 146,
                      width: double.infinity,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            cacheWidth: 520,
                            errorBuilder: (_, _, _) {
                              // Header decoding may succeed even for a truncated frame.
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (!mounted || !identical(cover, bytes)) {
                                  return;
                                }
                                if (link.supportsVideoPreview) {
                                  (widget.pool ?? VideoPreviewPool.shared)
                                      .discard(link);
                                }
                                setState(() {
                                  cover = null;
                                  previewFailed = true;
                                });
                              });
                              return const SizedBox.shrink();
                            },
                          ),
                          if (link.video)
                            Center(
                              child: Container(
                                width: 46,
                                height: 46,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0x9b090c12),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0x71ffffff),
                                  ),
                                ),
                                child: Lucide(
                                  LucideIcons.play,
                                  size: 22,
                                  color: const Color(0xffffffff),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(11),
                    child: Row(
                      children: [
                        if (cover == null || !link.video)
                          Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: link.video
                                  ? tint
                                  : tint.withValues(alpha: .14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Lucide(
                              opening
                                  ? LucideIcons.refreshCw
                                  : link.video
                                  ? LucideIcons.play
                                  : LucideIcons.externalLink,
                              size: 20,
                              color: link.video
                                  ? const Color(0xffffffff)
                                  : tint,
                            ),
                          ),
                        if (cover == null || !link.video)
                          const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: c.text,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                link.video && info != null
                                    ? [
                                        link.title,
                                        if (info!.description.isNotEmpty)
                                          info!.description,
                                      ].join(' · ')
                                    : link.host,
                                textDirection: TextDirection.ltr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.text2, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!link.video && info?.description.isNotEmpty == true)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(11, 0, 11, 10),
                      child: Text(
                        info!.description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.text2, fontSize: 13),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (info == null ||
              (cover == null &&
                  (link.video || info?.image != null || previewFailed)))
            Pressable(
              label: t('linkLoad'),
              onTap: _load,
              builder: (_, down) => Container(
                constraints: const BoxConstraints(minHeight: kBtnMin),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.divider, width: .5)),
                  color: down ? c.surface2 : c.surface,
                ),
                child: Row(
                  children: [
                    Lucide(
                      !loading ? LucideIcons.picture : LucideIcons.refreshCw,
                      color: c.actionText,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        loading
                            ? t('linkLoading')
                            : previewFailed
                            ? '${t(info == null ? 'linkFailed' : 'posterFailed')} · ${t('retry')}'
                            : t('linkLoad'),
                        style: TextStyle(
                          color: c.actionText,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
