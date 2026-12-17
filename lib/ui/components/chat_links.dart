import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/chat_links.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;

const _player = MethodChannel('messenger/player');

Future<void> openChatLink(ChatLink link) async {
  LinkReader? reader;
  try {
    if (!link.video) {
      if (!await launchUrl(link.uri, mode: LaunchMode.externalApplication)) {
        throw const FormatException();
      }
      return;
    }
    var id = link.id;
    if (id == null) {
      reader = LinkReader();
      id = await reader
          .resolveTikTok(link)
          .timeout(const Duration(seconds: 10));
    }
    if (id == null ||
        await _player.invokeMethod<bool>('play', {
              'id': id,
              'provider': link.provider,
              'close': t('close'),
              'page': t('playerPage'),
            }) !=
            true) {
      throw const FormatException();
    }
  } catch (_) {
    toast(t(link.video ? 'videoFailed' : 'linkFailed'));
  } finally {
    reader?.close();
  }
}

class LinkedMessage extends StatefulWidget {
  const LinkedMessage(this.text, this.fg, {super.key});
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
        TapGestureRecognizer()..onTap = () => unawaited(openChatLink(hit.link)),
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
          style: TextStyle(fontSize: 15, color: widget.fg),
        ),
        for (final link in unique.values.take(3))
          _LinkCard(link, key: ValueKey(link.uri)),
      ],
    );
  }
}

class _LinkCard extends StatefulWidget {
  const _LinkCard(this.link, {super.key});
  final ChatLink link;
  @override
  State<_LinkCard> createState() => _LinkCardState();
}

class _LinkCardState extends State<_LinkCard> {
  LinkReader? active;
  LinkDetails? info;
  Uint8List? cover;
  bool opening = false;

  @override
  void dispose() {
    active?.close();
    super.dispose();
  }

  Future<void> _load() async {
    if (active != null) return;
    final reader = LinkReader();
    setState(() => active = reader);
    try {
      final (result, bytes) = await reader
          .preview(widget.link)
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      info = result;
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
    } catch (_) {
      if (mounted && info == null) toast(t('linkFailed'));
    } finally {
      reader.close();
      if (mounted) setState(() => active = null);
    }
  }

  Future<void> _open() async {
    if (opening) return;
    setState(() => opening = true);
    try {
      await openChatLink(widget.link);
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
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: c.border),
        color: c.surface,
      ),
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
                      height: 128,
                      width: double.infinity,
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.cover,
                        cacheWidth: 520,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(11),
                    child: Row(
                      children: [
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
                            color: link.video ? const Color(0xffffffff) : tint,
                          ),
                        ),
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
                                link.host,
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
                  if (info?.description.isNotEmpty == true)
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
          if (info == null)
            Pressable(
              label: t('linkLoad'),
              onTap: _load,
              builder: (_, down) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.border)),
                  color: down ? c.surface2 : c.surface,
                ),
                child: Row(
                  children: [
                    Lucide(
                      active == null
                          ? LucideIcons.picture
                          : LucideIcons.refreshCw,
                      color: c.accent,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        t(active == null ? 'linkLoad' : 'linkLoading'),
                        style: TextStyle(
                          color: c.accent,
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
