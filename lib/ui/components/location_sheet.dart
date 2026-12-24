import 'dart:math' as math;
import 'offline_atlas.dart';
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

class LocationBubble extends StatefulWidget {
  const LocationBubble(
    this.point,
    this.color, {
    super.key,
    this.radar,
    this.compact = false,
  });
  final VoidCallback? radar;
  final bool compact;
  final ChatPoint point;
  final Color color;
  @override
  State<LocationBubble> createState() => _LocationBubbleState();
}

class _LocationBubbleState extends State<LocationBubble> {
  bool expanded = false;
  ChatPoint get point => widget.point;
  Color get color => widget.color;
  @override
  void didUpdateWidget(LocationBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.point.message != point.message) expanded = false;
  }

  void toggle() => setState(() => expanded = !expanded);
  Future<void> copy() async {
    await copySensitive(point.coordinates);
    toast(t('pointCopied'));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final motion = !MediaQuery.disableAnimationsOf(context);
    final duration = Duration(milliseconds: motion ? 280 : 0);
    final ink = widget.compact || color == c.onAction && color != c.text
        ? color
        : c.action;
    final wideText = MediaQuery.textScalerOf(context).scale(13) > 15;
    Widget button(
      LucideData icon,
      String name,
      VoidCallback onTap, {
      bool primary = false,
    }) {
      final label = t(name);
      return Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              color: (primary ? ink : color).withValues(
                alpha: primary ? 0.14 : .06,
              ),
              border: Border.all(
                color: (primary ? ink : color).withValues(
                  alpha: primary ? 0.4 : .10,
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Lucide(icon, size: 17, color: primary ? ink : color),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: color,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget pair(Widget left, Widget right) => wideText
        ? Column(children: [left, const SizedBox(height: 6), right])
        : Row(
            children: [
              Expanded(child: left),
              const SizedBox(width: 6),
              Expanded(child: right),
            ],
          );
    final supported = point.lat.abs() <= 85.05112878;
    return SizedBox(
      width: widget.compact ? null : 288,
      child: Column(
        crossAxisAlignment: widget.compact
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.compact) ...[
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
                if (widget.radar != null) _action(t('radar'), widget.radar!),
                _action(t('copyPoint'), copy),
              ],
            ),
          ] else ...[
            FutureBuilder<OfflineAtlas>(
              future: _chatAtlas,
              initialData: _geometry,
              builder: (context, snapshot) {
                final atlas = snapshot.data;
                final place = atlas?.nearbyName(point);
                return Semantics(
                  label: place == null ? null : t('location'),
                  button: supported && !snapshot.hasError,
                  expanded: expanded,
                  child: GestureDetector(
                    key: const ValueKey('location-toggle'),
                    behavior: HitTestBehavior.opaque,
                    onTap: supported && !snapshot.hasError ? toggle : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (supported && !snapshot.hasError)
                          TweenAnimationBuilder<double>(
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            tween: Tween(end: expanded ? 1.0 : 0.0),
                            builder: (context, v, child) => DecoratedBox(
                              position: DecorationPosition.foreground,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(17),
                                border: Border.all(
                                  color: ink.withValues(alpha: .28 + v * .45),
                                  width: 1.2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(17),
                                child: AspectRatio(
                                  aspectRatio: 1.85 - .85 * v,
                                  child: atlas == null
                                      ? ColoredBox(
                                          color: c.surface2,
                                          child: const Center(
                                            child: Lucide(locationPin),
                                          ),
                                        )
                                      : RepaintBoundary(
                                          child: CustomPaint(
                                            key: const ValueKey(
                                              'location-preview',
                                            ),
                                            painter: AtlasPainter(
                                              atlas,
                                              AtlasCamera(
                                                projectPoint(
                                                  point.lat,
                                                  point.lon,
                                                ),
                                                7.5 + v * 1.5,
                                              ),
                                              const [],
                                              null,
                                              null,
                                              null,
                                              c,
                                              chatPin: true,
                                            ),
                                            foregroundPainter: _RedPin(
                                              c.danger,
                                              ink,
                                              v,
                                            ),
                                            child: Align(
                                              alignment: Alignment.bottomRight,
                                              child: Container(
                                                margin: const EdgeInsets.all(7),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: c.surface.withValues(
                                                    alpha: .9,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  'Natural Earth · © GeoNames',
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    color: c.text,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Lucide(locationPin, size: 21, color: ink),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    place == null
                                        ? t('location')
                                        : t('nearPin', {'place': place}),
                                    style: TextStyle(
                                      color: color,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                    ),
                                  ),
                                  Text(
                                    point.coordinates,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: color.withValues(alpha: .83),
                                      letterSpacing: .35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (supported && !snapshot.hasError)
                              AnimatedRotation(
                                turns: expanded ? -.25 : .25,
                                duration: duration,
                                child: Lucide(
                                  LucideIcons.chevronRight,
                                  size: 18,
                                  color: color,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            pair(
              button(
                LucideIcons.foldedMap,
                'openMap',
                point.open,
                primary: true,
              ),
              button(
                LucideIcons.externalLink,
                'openMapApp',
                point.openApp,
                primary: true,
              ),
            ),
            const SizedBox(height: 6),
            if (widget.radar != null)
              pair(
                button(LucideIcons.scanFrame, 'radar', widget.radar!),
                button(LucideIcons.copy, 'copyPoint', copy),
              )
            else
              button(LucideIcons.copy, 'copyPoint', copy),
          ],
        ],
      ),
    );
  }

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
  bool waiting = false, manual = false;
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
      setState(() {
        point = null;
        manual = false;
      });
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
    final fix = await _gps.read(
      chatPoint: widget.locationOnly && widget.radioWarning == null,
    );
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
                t('chooseMapPin'),
                opens: true,
                onTap: () {
                  _clipboardRequest++;
                  setState(() {
                    point = ChatPoint.checked(45.9, 24.95);
                    error = null;
                    manual = true;
                  });
                },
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
          if (!manual)
            RSheetText(t('confirmPoint', {'name': widget.recipient})),
          if (widget.locationOnly && widget.radioWarning == null) ...[
            _PinMap(pos, manual, (p) {
              if (!closed) {
                setState(() {
                  point = p;
                  manual = false;
                });
              }
            }),
            const SizedBox(height: 8),
          ],
          if (!manual)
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
                    c.actionText,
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
                (LucideIcons.foldedMap, t('pastePoint'), _paste, c.actionText),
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
                        radius: kRadiusButton,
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
                                width: 44,
                                height: 44,
                                alignment: Alignment.center,
                                decoration: c.control(
                                  tint.withValues(alpha: down ? .20 : .10),
                                  radius: kRadiusButton,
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
            if (pos != null && !manual)
              RBtn(
                text: t('send'),
                onTap: () {
                  if (closed || manual || pos != point) return;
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

class _PinMap extends StatefulWidget {
  const _PinMap(this.point, this.manual, this.choose);
  final ChatPoint point;
  final bool manual;
  final ValueChanged<ChatPoint> choose;
  @override
  State<_PinMap> createState() => _PinMapState();
}

class _PinMapState extends State<_PinMap> {
  late final atlas = _chatAtlas;
  late AtlasCamera camera = AtlasCamera(
    projectPoint(widget.point.lat, widget.point.lon),
    widget.manual ? 2 : 7,
  );
  late AtlasCamera start;
  late Offset focus;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 190,
    child: FutureBuilder<OfflineAtlas>(
      future: atlas,
      initialData: _geometry,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text(t('noMapApp')));
        if (!snapshot.hasData) {
          return const Center(child: Lucide(LucideIcons.foldedMap));
        }
        return LayoutBuilder(
          builder: (context, box) {
            final mid = box.biggest.center(Offset.zero);
            return ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: GestureDetector(
                key: const ValueKey('chat-pin-map'),
                behavior: HitTestBehavior.opaque,
                onScaleStart: (e) {
                  start = camera;
                  focus = e.localFocalPoint - mid;
                },
                onScaleUpdate: (e) {
                  setState(
                    () => camera = start.move(
                      focus,
                      e.localFocalPoint - mid,
                      math.log(e.scale) / math.ln2,
                    ),
                  );
                },
                onTapUp: (e) {
                  final p =
                      camera.center + (e.localPosition - mid) / camera.pixels;
                  if (p.dy < 0 || p.dy > 1) return;
                  final lat =
                      360 /
                          math.pi *
                          math.atan(math.exp(math.pi * (1 - 2 * p.dy))) -
                      90;
                  widget.choose(
                    ChatPoint.checked(lat, (p.dx % 1) * 360 - 180)!,
                  );
                },
                child: CustomPaint(
                  painter: AtlasPainter(
                    snapshot.data!,
                    camera,
                    [
                      if (!widget.manual)
                        (
                          id: 1,
                          name: '',
                          point: projectPoint(
                            widget.point.lat,
                            widget.point.lon,
                          ),
                          stale: false,
                        ),
                    ],
                    1,
                    null,
                    null,
                    context.rc,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

// Share public geometry only. No chat coordinates are cached.
OfflineAtlas? _geometry;
final _chatAtlas = OfflineAtlas.load().then((atlas) => _geometry = atlas);

class _RedPin extends CustomPainter {
  const _RedPin(this.color, this.accent, this.phase);
  final Color accent;
  final double phase;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    for (final r in [16.0, 32.0, 48.0]) {
      canvas.drawCircle(
        Offset.zero,
        r * (.75 + phase * .25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..color = accent.withValues(
            alpha: (.6 - r / 105) + .25 * math.sin(math.pi * phase),
          ),
      );
    }
    final path = Path()
      ..moveTo(0, 0)
      ..cubicTo(-3, -8, -16, -16, -16, -27)
      ..arcToPoint(const Offset(16, -27), radius: const Radius.circular(16))
      ..cubicTo(16, -16, 3, -8, 0, 0)
      ..close();
    canvas.drawShadow(path, const Color(0x66000000), 3, false);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawCircle(
      const Offset(0, -27),
      6,
      Paint()..color = Color.lerp(color, const Color(0xff000000), .32)!,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RedPin old) =>
      old.color != color || old.phase != phase || old.accent != accent;
}
