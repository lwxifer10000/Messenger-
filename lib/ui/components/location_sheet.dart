import '../../services/private_clipboard.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../translations.dart';
import '../shared_widgets.dart';
import 'chat_document.dart';
import '../ui_request_state.dart';

import 'location_sensors.dart';
export 'location_sensors.dart' show ChatPoint, GpsRequest, LocalCompass;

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
            await copySensitive(point.coordinates);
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
  final _gps = GpsRequest();
  ChatPoint? point;
  String? error;
  bool waiting = false;
  bool closed = false;
  int _clipboardRequest = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _stop() {
    closed = true;
    if (waiting) {
      waiting = false;
      _gps.cancel();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (closed ||
        (state != AppLifecycleState.hidden &&
            state != AppLifecycleState.paused &&
            state != AppLifecycleState.detached)) {
      return;
    }
    _clipboardRequest++;
    if (waiting) {
      _stop();
      widget.dismiss();
    } else if (point != null) {
      // Do not leave a previously confirmed-looking position ready to send.
      setState(() => point = null);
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
    final fix = await _gps.read();
    if (!mounted || closed || fix == null) return;
    final result = fix.point;
    final reason = fix.error;
    setState(() {
      waiting = false;
      point = result;
      error = result == null ? reason : null;
    });
  }

  Future<void> _paste() async {
    final token = ++_clipboardRequest;
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      // Access to the clipboard can be denied by the system.
    }
    if (!mounted ||
        closed ||
        waiting ||
        point != null ||
        token != _clipboardRequest) {
      return;
    }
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
                  if (closed || pos != point) return;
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
