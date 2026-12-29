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

class LocationHeading extends StatelessWidget {
  const LocationHeading({
    super.key,
    required this.icon,
    required this.title,
    required this.color,
    this.accuracy,
    this.distance,
  });
  final LucideData icon;
  final String title;
  final Color color;
  final int? accuracy, distance;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: color, fontSize: 12);
    final metrics = [
      if (distance != null)
        Text(t('friendDistance', {'distance': '$distance m'}), style: style),
      if (accuracy != null)
        Text(
          '±$accuracy m',
          semanticsLabel: t('gpsAccuracy', {'meters': accuracy}),
          style: style,
        ),
    ];
    return Row(
      children: [
        Lucide(icon, size: 19, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
        ),
        if (metrics.isNotEmpty) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: metrics,
            ),
          ),
        ],
      ],
    );
  }
}

/// A live fix is shown only while the direct session is current. No map
/// provider receives a position until the user chooses an external action.
class LiveMapCard extends StatelessWidget {
  const LiveMapCard(
    this.point, {
    super.key,
    required this.outgoing,
    required this.openContacts,
  });
  final ChatPoint point;
  final bool outgoing;
  final VoidCallback openContacts;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final fg = outgoing ? c.onAction : c.text;
    return Align(
      alignment: outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .84,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: outgoing ? c.action : c.surface2,
            borderRadius: BorderRadius.circular(21),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LocationHeading(
                icon: LucideIcons.pulse,
                title: t('chatLive'),
                color: fg,
                accuracy: point.accuracy,
              ),
              const SizedBox(height: 8),
              LocationBubble(point, fg, openContacts: openContacts),
            ],
          ),
        ),
      ),
    );
  }
}

class LocationBubble extends StatefulWidget {
  const LocationBubble(
    this.point,
    this.color, {
    super.key,
    this.radar,
    this.openContacts,
    this.compact = false,
    this.heading,
  });
  final VoidCallback? radar;
  final VoidCallback? openContacts;
  final bool compact;
  final Widget? heading;
  final ChatPoint point;
  final Color color;
  @override
  State<LocationBubble> createState() => _LocationBubbleState();
}

class _LocationBubbleState extends State<LocationBubble>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3000),
  );
  bool copied = false;
  int copyId = 0;
  void syncMotion() {
    if (widget.compact || MediaQuery.disableAnimationsOf(context)) {
      clock.stop();
      clock.value = 0;
    } else if (!clock.isAnimating) {
      clock.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion();
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  bool expanded = false;
  ChatPoint get point => widget.point;
  Color get color => widget.color;
  @override
  void didUpdateWidget(LocationBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.compact != widget.compact) syncMotion();
    if (oldWidget.point.message != point.message) {
      if (widget.openContacts == null) expanded = false;
      copied = false;
      copyId++;
    }
  }

  void toggle() => setState(() => expanded = !expanded);
  Future<void> copy() async {
    final id = ++copyId;
    await copySensitive(point.coordinates);
    if (!mounted || id != copyId) return;
    toast(t('pointCopied'));
    if (widget.compact) return;
    setState(() => copied = true);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted && id == copyId) setState(() => copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final motion = !MediaQuery.disableAnimationsOf(context);
    final duration = Duration(milliseconds: motion ? 280 : 0);
    final ink = widget.compact || color == c.onAction && color != c.text
        ? color
        : c.action;
    const white = Color(0xfff4f7ff);
    final accent = Color.lerp(const Color(0xff43f4eb), c.action, .2)!;
    final actions = [
      RIconBtn(
        label: t('openMap'),
        icon: LucideIcons.foldedMap,
        color: white,
        onTap: point.open,
      ),
      RIconBtn(
        label: t('openMapApp'),
        icon: LucideIcons.externalLink,
        color: white,
        onTap: point.openApp,
      ),
      RIconBtn(
        label: t('copyPoint'),
        onTap: copy,
        child: AnimatedSwitcher(
          duration: duration,
          child: Lucide(
            copied ? LucideIcons.check : LucideIcons.copy,
            key: ValueKey(copied),
            color: copied ? accent : white,
          ),
        ),
      ),
    ];
    final supported = point.lat.abs() <= 85.05112878;
    return SizedBox(
      width: widget.compact ? null : 288,
      child: Column(
        crossAxisAlignment: widget.compact
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.heading case final heading?) ...[
            heading,
            const SizedBox(height: 8),
          ],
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
              future: chatAtlas,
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
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                Center(
                                                  child: RepaintBoundary(
                                                    child: CustomPaint(
                                                      key: const ValueKey(
                                                        'location-beacon',
                                                      ),
                                                      size: const Size.square(
                                                        112,
                                                      ),
                                                      painter: _Beacon(
                                                        clock,
                                                        accent,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                if (widget.openContacts != null)
                                                  Positioned.fill(
                                                    child: Semantics(
                                                      button: true,
                                                      label: t(
                                                        'openContactsMap',
                                                      ),
                                                      child: GestureDetector(
                                                        key: const ValueKey(
                                                          'live-map-surface',
                                                        ),
                                                        behavior:
                                                            HitTestBehavior
                                                                .opaque,
                                                        onTap:
                                                            widget.openContacts,
                                                      ),
                                                    ),
                                                  ),
                                                Align(
                                                  alignment:
                                                      Alignment.bottomRight,
                                                  child: Container(
                                                    margin:
                                                        const EdgeInsets.all(7),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 3,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: c.surface
                                                          .withValues(
                                                            alpha: .9,
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            8,
                                                          ),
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
                                              ],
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
                                  if (place != null || widget.heading == null)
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
            DecoratedBox(
              decoration: BoxDecoration(
                color: Color.lerp(const Color(0xff0d1829), c.action, .08),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceEvenly,
                children: actions,
              ),
            ),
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
    this.startLive,
    required this.sendPoint,
  });
  final bool locationOnly;
  final ValueChanged<int>? startLive;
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
  bool live = false;
  int minutes = 15;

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
    } else if (live) {
      setState(() => live = false);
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
      if (live && widget.startLive != null) {
        final c = context.rc;
        return RSheet(
          label: t('chatLive'),
          onDismiss: cancel,
          children: [
            RActionHeader(
              t('chatLive'),
              cancel,
              t('cancel'),
              leading: const RIconFrame(LucideIcons.pulse),
            ),
            const Center(child: _SignalArt(radar: true)),
            RSheetText(t('chatLiveConsent', {'name': widget.recipient})),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in {
                  15: '15 min',
                  30: '30 min',
                  60: '1 h',
                  1440: '24 h',
                  0: t('chatLiveUnlimited'),
                }.entries)
                  Pressable(
                    label: item.value,
                    selected: minutes == item.key,
                    radius: 22,
                    onTap: () => setState(() => minutes = item.key),
                    builder: (context, pressed) {
                      final selected = minutes == item.key;
                      return AnimatedContainer(
                        duration: motion(
                          context,
                          const Duration(milliseconds: 190),
                        ),
                        alignment: null,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 86,
                          minHeight: 48,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          color: selected
                              ? c.action
                              : pressed
                              ? c.surface2
                              : c.surface,
                          border: Border.all(
                            color: selected
                                ? c.action
                                : c.text.withValues(alpha: .21),
                          ),
                          boxShadow: [
                            if (selected)
                              BoxShadow(
                                color: c.action.withValues(alpha: .18),
                                blurRadius: 10,
                              ),
                          ],
                        ),
                        child: Text(
                          item.value,
                          textAlign: TextAlign.center,
                          style: rs(
                            context,
                            RipploText.rowLabel,
                            selected ? c.onAction : c.text,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            RBtn(
              text: t('chatLiveStart'),
              icon: LucideIcons.pulse,
              onTap: () {
                if (!closed && live) widget.startLive?.call(minutes);
              },
            ),
          ],
        );
      }
      return RSheet(
        label: title,
        onDismiss: cancel,
        children: [
          RActionHeader(
            title,
            cancel,
            t('cancel'),
            leading: RIconFrame(locationPin, color: context.rc.actionText),
            decorateTitle: (name) => Row(
              children: [
                Expanded(child: name),
                RIconBtn(
                  icon: LucideIcons.download,
                  label: t('atlasDetails'),
                  color: context.rc.text2,
                  onTap: () => showGeneralDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    pageBuilder: (ctx, _, _) => Material(
                      color: ctx.rc.bg,
                      child: RPage(
                        fixedHeader: Row(children: [
                          RIconBtn(icon: LucideIcons.chevronLeft, label: t('back'),
                            onTap: () => Navigator.of(ctx).pop()),
                          Expanded(child: Text(t('atlasDetails'), style: rs(ctx, RipploText.titleMedium))),
                        ]),
                        children: const [AtlasSettings()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (error != null) RSheetText(t(error!)),
          RCard(
            marginBottom: 0,
            children: [
              REntry(
                locationPin,
                t('currentPoint'),
                subtitle: RHint(locale.value == 'ro'
                    ? 'Verifică poziția înainte de trimitere'
                    : 'Review your position before sending'),
                iconColor: context.rc.ok,
                opens: true,
                onTap: _locate,
              ),
              REntry(
                LucideIcons.foldedMap,
                locale.value == 'ro' ? 'Alege pe hartă' : 'Choose on map',
                subtitle: RHint(locale.value == 'ro'
                    ? 'Plasează un pin pe harta offline'
                    : 'Drop a pin on the offline map'),
                iconColor: context.rc.actionText,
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
              if (widget.startLive != null)
                REntry(
                  LucideIcons.pulse,
                  t('chatLive'),
                  iconColor: context.rc.warn,
                  subtitle: RHint(locale.value == 'ro'
                      ? 'Alege durata partajării'
                      : 'Choose how long to share'),
                  opens: true,
                  onTap: () => setState(() => live = true),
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
        if (widget.locationOnly && widget.radioWarning == null)
          RActionHeader(
            t(
              manual
                  ? 'chooseMapPin'
                  : pos != null && pos.accuracy == null
                  ? 'pinnedPoint'
                  : 'currentPoint',
            ),
            cancel,
            t('close'),
            leading: RIconFrame(manual ? LucideIcons.foldedMap : locationPin),
          )
        else
          RSheetTitle(title),
        if (widget.radioWarning case final warning?)
          Text(warning, style: rs(context, RipploText.body, context.rc.warn)),
        if (waiting) ...[
          const Center(child: _SignalArt(radar: false)),
          const SizedBox(height: 12),
          RSheetText(t('gpsWaiting')),
        ] else if (pos != null) ...[
          if (widget.radioWarning != null || !widget.locationOnly)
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
          if (widget.radioWarning != null || !widget.locationOnly)
            Text(pos.coordinates, style: rs(context, RipploText.sheetTitle))
          else if (!manual) ...[
            Row(
              children: [
                const RIconFrame(locationPin),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    pos.coordinates,
                    style: rs(context, RipploText.rowLabel),
                  ),
                ),
              ],
            ),
            RSheetText(t('confirmPoint', {'name': widget.recipient})),
          ],
          const SizedBox(height: 8),
          if (pos.accuracy != null)
            RSheetText(t('gpsAccuracy', {'meters': pos.accuracy})),
          RSheetText(
            t(
              manual
                  ? 'chatLivePin'
                  : widget.radioWarning == null
                  ? 'pointOnce'
                  : 'radioPositionLive',
            ),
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
                icon: widget.radioWarning != null || !widget.locationOnly
                    ? null
                    : LucideIcons.send,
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
  late final atlas = chatAtlas;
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
                    const [],
                    null,
                    null,
                    null,
                    context.rc,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (!widget.manual)
                        Center(
                          child: Transform.translate(
                            offset: camera.offset(
                              projectPoint(widget.point.lat, widget.point.lon),
                            ),
                            child: const _SignalArt(radar: false),
                          ),
                        ),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: Container(
                          margin: const EdgeInsets.all(6),
                          padding: const EdgeInsets.all(3),
                          color: context.rc.surface.withValues(alpha: .88),
                          child: Text(
                            'Natural Earth · © GeoNames',
                            style: TextStyle(
                              fontSize: 9,
                              color: context.rc.text,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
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
OfflineAtlas? get cachedChatAtlas => _geometry;
final chatAtlas = OfflineAtlas.load().then((atlas) => _geometry = atlas);

// Paint independently of the offline atlas. Ripples indicate the shared
// coordinate, never a new GPS fix.
class _Beacon extends CustomPainter {
  _Beacon(this.clock, this.accent, {this.radar = false})
    : super(repaint: clock);
  final Animation<double> clock;
  final Color accent;
  final bool radar;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final phase = clock.value;
    final pen = Paint();
    if (radar) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      final wave = phase * 2 % 1;
      canvas.drawCircle(
        Offset.zero,
        radius * (.15 + .75 * wave),
        pen
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent.withValues(alpha: .55 * (1 - wave)),
      );
      for (final r in [.47, .92]) {
        canvas.drawCircle(
          Offset.zero,
          radius * r,
          pen
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = accent.withValues(alpha: r > .5 ? .96 : .52),
        );
      }
      pen
        ..style = PaintingStyle.fill
        ..color = accent;
      canvas.drawCircle(const Offset(-6, -5), 2, pen);
      canvas.drawCircle(const Offset(6, 7), 1.6, pen);
      canvas.drawCircle(Offset.zero, 2, pen);
      canvas.rotate(phase * 2 * math.pi - .8);
      final rect = Rect.fromCircle(center: Offset.zero, radius: radius * .91);
      canvas.drawCircle(
        Offset.zero,
        radius * .91,
        pen
          ..shader = SweepGradient(
            colors: [
              accent.withValues(alpha: 0),
              accent.withValues(alpha: .78),
            ],
            stops: const [.74, 1],
          ).createShader(rect),
      );
      canvas.drawLine(
        Offset.zero,
        Offset(radius * .91, 0),
        pen
          ..shader = null
          ..strokeWidth = 1.4,
      );
      canvas.restore();
      return;
    }
    final pulse = .5 + .5 * math.cos(phase * 6 * math.pi);
    canvas.drawCircle(
      center,
      radius,
      pen
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: .36 + .15 * pulse),
            accent.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    pen
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (var i = 0; i < 3; i++) {
      final progress = (phase + i / 3) % 1;
      canvas.drawCircle(
        center,
        8 + (radius - 9) * progress,
        pen..color = accent.withValues(alpha: .79 * (1 - progress)),
      );
    }
    pen.style = PaintingStyle.fill;
    canvas.drawCircle(center, 8 + pulse, pen..color = const Color(0x5503243b));
    canvas.drawCircle(
      center,
      6.6 + pulse,
      pen..color = const Color(0xffffffff),
    );
    canvas.drawCircle(center, 5 + pulse, pen..color = accent);
  }

  @override
  bool shouldRepaint(_Beacon old) =>
      old.accent != accent || old.clock != clock || old.radar != radar;
}

class _SignalArt extends StatefulWidget {
  const _SignalArt({required this.radar});
  final bool radar;
  @override
  State<_SignalArt> createState() => _SignalArtState();
}

class _SignalArtState extends State<_SignalArt>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      clock.stop();
      clock.value = 0;
    } else if (!clock.isAnimating) {
      clock.repeat();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.square(widget.radar ? 72 : 102),
      painter: _Beacon(clock, context.rc.ok, radar: widget.radar),
    ),
  );
}
