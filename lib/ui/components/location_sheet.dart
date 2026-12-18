import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../translations.dart';
import '../shared_widgets.dart';
import 'chat_document.dart';
import '../ui_request_state.dart';

/// Only a latitude/longitude pair. Never launch arbitrary text from a message.
class ChatPoint {
  const ChatPoint._(this.lat, this.lon, this.accuracy);
  final double lat, lon;
  final int? accuracy;

  static ChatPoint? checked(double lat, double lon, [double? accuracy]) {
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
      return null;
    }
    return ChatPoint._(
      lat,
      lon,
      accuracy != null && accuracy.isFinite && accuracy >= 0
          ? accuracy.ceil()
          : null,
    );
  }

  static final _pair = RegExp(
    r'^(-?[0-9]{1,3}(?:\.[0-9]{1,12})?), *(-?[0-9]{1,3}(?:\.[0-9]{1,12})?)$',
  );

  static ChatPoint? parse(String? value, {bool clipboard = false}) {
    if (value == null || value.length > 80) return null;
    var input = value.trim();
    if (input.startsWith('geo:')) {
      input = input.substring(4);
    } else if (!clipboard) {
      return null;
    }
    final m = _pair.firstMatch(input);
    if (m == null) return null;
    return checked(double.parse(m[1]!), double.parse(m[2]!));
  }

  String get coordinates =>
      '${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)}';
  String get message => 'geo:$coordinates';

  Future<void> open() async {
    final uri = Platform.isAndroid
        ? Uri.parse('$message?q=$coordinates')
        : Uri.https('www.openstreetmap.org', '/', {
            'mlat': lat.toStringAsFixed(5),
            'mlon': lon.toStringAsFixed(5),
          });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    toast(t('noMapApp'));
  }
}

const locationPin = LucideData('LocationPin', [
  0,
  12,
  22,
  2,
  10,
  20,
  4,
  14,
  4,
  10,
  2,
  4,
  5.6,
  7.6,
  2,
  12,
  2,
  2,
  16.4,
  2,
  20,
  5.6,
  20,
  10,
  2,
  20,
  14,
  14,
  20,
  12,
  22,
  5,
  6,
  12,
  10,
  3,
  3,
]);

class LocationBubble extends StatelessWidget {
  const LocationBubble(this.point, this.color, {super.key, this.radar});
  final VoidCallback? radar;
  final ChatPoint point;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Lucide(locationPin, size: 18, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              t('location'),
              style: TextStyle(fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Text(point.coordinates),
      ),
      Wrap(
        spacing: 16,
        children: [
          _action(t('openMap'), point.open),
          if (radar != null) _action(t('radar'), radar!),
          _action(t('copyPoint'), () async {
            await Clipboard.setData(ClipboardData(text: point.coordinates));
            toast(t('pointCopied'));
          }),
        ],
      ),
    ],
  );

  Widget _action(String label, VoidCallback action) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: action,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Text(
          label,
          style: TextStyle(
            decoration: TextDecoration.underline,
            decorationColor: color,
          ),
        ),
      ),
    ),
  );
}

class AttachmentSheet extends StatefulWidget {
  const AttachmentSheet({
    super.key,
    required this.recipient,
    required this.dismiss,
    required this.pickMedia,
    this.radioWarning,
    this.pickTiny,
    this.pickDocument,
    this.pickVideo,
    this.locationOnly = false,
    required this.sendPoint,
  });
  final bool locationOnly;
  final String recipient;
  final String? radioWarning;
  final VoidCallback dismiss, pickMedia;
  final VoidCallback? pickTiny, pickDocument, pickVideo;
  final ValueChanged<ChatPoint> sendPoint;

  @override
  State<AttachmentSheet> createState() => _AttachmentSheetState();
}

class _AttachmentSheetState extends State<AttachmentSheet>
    with WidgetsBindingObserver {
  static const channel = MethodChannel('messenger/chat_location');
  ChatPoint? point;
  String? error;
  bool waiting = false;
  bool closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _stop() {
    closed = true;
    if (waiting) {
      waiting = false;
      unawaited(channel.invokeMethod<void>('cancel').catchError((Object _) {}));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && waiting) {
      _stop();
      widget.dismiss();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  Future<void> _locate() async {
    if (waiting || closed) return;
    setState(() {
      waiting = true;
      error = null;
    });
    ChatPoint? result;
    String reason = 'gpsUnavailable';
    try {
      final values = await channel.invokeListMethod<num?>('current');
      if (values != null &&
          values.length == 3 &&
          values[0] != null &&
          values[1] != null) {
        result = ChatPoint.checked(
          values[0]!.toDouble(),
          values[1]!.toDouble(),
          values[2]?.toDouble(),
        );
      }
    } on PlatformException catch (e) {
      reason = switch (e.code) {
        'permission' => 'gpsPermission',
        'disabled' => 'gpsDisabled',
        'timeout' => 'gpsTimeout',
        _ => 'gpsUnavailable',
      };
    } on Object {
      reason = 'gpsUnavailable';
    }
    if (!mounted || closed) return;
    setState(() {
      waiting = false;
      point = result;
      error = result == null ? reason : null;
    });
  }

  Future<void> _paste() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      // Access to the clipboard can be denied by the system.
    }
    if (!mounted || closed || waiting || point != null) return;
    setState(() {
      point = ChatPoint.parse(data?.text, clipboard: true);
      error = point == null ? 'invalidPoint' : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pos = point;
    final title = t(
      widget.locationOnly ||
              pos != null ||
              waiting ||
              widget.radioWarning != null
          ? 'location'
          : 'attachments',
    );
    void cancel() {
      _stop();
      widget.dismiss();
    }

    if (widget.locationOnly &&
        widget.radioWarning == null &&
        !waiting &&
        pos == null) {
      return RSheet(
        label: title,
        onDismiss: cancel,
        children: [
          RActionHeader(title, cancel, t('cancel')),
          if (error != null) RSheetText(t(error!)),
          RCard(
            marginBottom: 0,
            children: [
              REntry(
                locationPin,
                t('currentPoint'),
                iconColor: context.rc.ok,
                subtitle: RHint(t('pointOnce')),
                opens: true,
                onTap: _locate,
              ),
              REntry(
                LucideIcons.foldedMap,
                t('pasteCoords'),
                subtitle: RHint(t('pastePointHint')),
                opens: true,
                onTap: _paste,
              ),
            ],
          ),
        ],
      );
    }
    return RSheet(
      label: title,
      onDismiss: cancel,
      children: [
        RSheetTitle(title),
        if (widget.radioWarning case final warning?)
          Text(warning, style: rs(context, RipploText.body, context.rc.warn)),
        if (waiting) ...[
          const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw))),
          const SizedBox(height: 12),
          RSheetText(t('gpsWaiting')),
        ] else if (pos != null) ...[
          RSheetText(t('confirmPoint', {'name': widget.recipient})),
          Text(pos.coordinates, style: rs(context, RipploText.sheetTitle)),
          const SizedBox(height: 8),
          if (pos.accuracy != null)
            RSheetText(t('gpsAccuracy', {'meters': pos.accuracy})),
          RSheetText(
            t(widget.radioWarning == null ? 'pointOnce' : 'radioPositionLive'),
          ),
        ] else ...[
          if (error != null) RSheetText(t(error!)),
          LayoutBuilder(
            builder: (context, box) {
              final c = context.rc;
              final actions = [
                if (!widget.locationOnly && widget.radioWarning == null)
                  (
                    LucideIcons.picture,
                    t('attach'),
                    widget.pickMedia,
                    c.accent,
                  ),
                if (widget.pickVideo != null && widget.radioWarning == null)
                  (
                    LucideIcons.play,
                    t('galleryVideo'),
                    widget.pickVideo!,
                    const Color(0xffed6689),
                  ),
                if (widget.pickDocument != null && widget.radioWarning == null)
                  (
                    fileIcon,
                    t('documentPick'),
                    widget.pickDocument!,
                    const Color(0xff9372df),
                  ),
                (
                  locationPin,
                  t('sharePoint'),
                  _locate,
                  const Color(0xff23ae86),
                ),
                if (widget.pickTiny != null)
                  (
                    LucideIcons.radioTower,
                    t('meshPhoto'),
                    widget.pickTiny!,
                    const Color(0xffdf8f32),
                  ),
                (LucideIcons.foldedMap, t('pastePoint'), _paste, c.accent),
              ];
              final n = actions.length;
              final minWidth = MediaQuery.textScalerOf(context).scale(12) > 15
                  ? 96.0
                  : 64.0;
              final capacity = (box.maxWidth / minWidth).floor().clamp(1, n);
              final cols = n == 6 && capacity >= 3 && capacity < 6
                  ? 3
                  : capacity;
              return Wrap(
                alignment: WrapAlignment.center,
                runSpacing: 10,
                children: [
                  for (final (icon, label, tap, tint) in actions)
                    SizedBox(
                      width: box.maxWidth / cols,
                      child: Pressable(
                        label: label,
                        radius: 14,
                        onTap: tap,
                        builder: (context, down) => Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 4,
                            horizontal: 1,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: tint.withValues(
                                    alpha: down ? 0.28 : 0.14,
                                  ),
                                ),
                                child: Lucide(icon, size: 22, color: tint),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                label,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: c.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
        ],
        RSheetActions(
          children: [
            RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: cancel),
            if (pos != null)
              RBtn(
                text: t('send'),
                onTap: () {
                  if (closed) return;
                  _stop();
                  widget.sendPoint(pos);
                },
              ),
          ],
        ),
      ],
    );
  }
}
