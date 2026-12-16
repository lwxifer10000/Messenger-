import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import 'location_sheet.dart';

const _rad = math.pi / 180;
({double meters, double degrees}) direction(ChatPoint a, ChatPoint b) {
  final x = a.lat * _rad, y = b.lat * _rad, d = (b.lon - a.lon) * _rad;
  final h =
      math.pow(math.sin((y - x) / 2), 2) +
      math.cos(x) * math.cos(y) * math.pow(math.sin(d / 2), 2);
  final bearing = math.atan2(
    math.sin(d) * math.cos(y),
    math.cos(x) * math.sin(y) - math.sin(x) * math.cos(y) * math.cos(d),
  );
  return (
    meters: 12742000 * math.asin(math.sqrt(h.clamp(0, 1))),
    degrees: (bearing / _rad + 360) % 360,
  );
}

String _distance(double n) =>
    n < 1000 ? '${n.round()} m' : '${(n / 1000).toStringAsFixed(2)} km';

class ChatRadar extends StatefulWidget {
  const ChatRadar(
    this.messages,
    this.state,
    this.initial,
    this.close, {
    this.initialOrigin,
    super.key,
  });
  final List<Msg> messages;
  final RipploState state;
  final String initial;
  final VoidCallback close;
  final ChatPoint? initialOrigin;
  @override
  State<ChatRadar> createState() => _ChatRadarState();
}

class _ChatRadarState extends State<ChatRadar> with WidgetsBindingObserver {
  static const channel = MethodChannel('messenger/chat_location');
  ChatPoint? origin;
  double? heading;
  bool waiting = false;
  String? error;
  String? selected;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    selected = widget.initial;
    origin = widget.initialOrigin;
    channel.setMethodCallHandler((call) async {
      if (mounted && call.method == 'heading') {
        setState(() => heading = call.arguments as double?);
      }
    });
    if (origin != null) unawaited(_sensor(true));
  }

  Future<void> _sensor(bool start) async {
    try {
      if (start && origin != null) {
        await channel.invokeMethod<bool>('startCompass', {
          'lat': origin!.lat,
          'lon': origin!.lon,
        });
      } else {
        await channel.invokeMethod<void>('stopCompass');
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      heading = null;
      unawaited(_sensor(false));
    } else if (origin != null) {
      unawaited(_sensor(true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    channel.setMethodCallHandler(null);
    unawaited(_sensor(false));
    if (waiting) {
      unawaited(channel.invokeMethod<void>('cancel').catchError((Object _) {}));
    }
    super.dispose();
  }

  Future<void> _fix() async {
    setState(() {
      waiting = true;
      error = null;
    });
    ChatPoint? result;
    var reason = 'gpsUnavailable';
    try {
      final data = await channel.invokeListMethod<num?>('current');
      if (data != null &&
          data.length == 3 &&
          data[0] != null &&
          data[1] != null) {
        result = ChatPoint.checked(
          data[0]!.toDouble(),
          data[1]!.toDouble(),
          data[2]?.toDouble(),
        );
      }
    } on PlatformException catch (e) {
      reason = switch (e.code) {
        'permission' => 'gpsPermission',
        'disabled' => 'gpsDisabled',
        'timeout' => 'gpsTimeout',
        _ => 'gpsUnavailable',
      };
    } on MissingPluginException {
      reason = 'gpsUnavailable';
    }
    if (!mounted) return;
    setState(() {
      waiting = false;
      error = result == null ? reason : null;
      origin = result;
      heading = null;
    });
    await _sensor(result != null);
  }

  @override
  Widget build(BuildContext context) {
    final entries = <({Msg msg, ChatPoint point, String name})>[];
    final seen = <String>{};
    for (final m in widget.messages.reversed) {
      if (m.unsent || m.att != null) continue;
      final p = ChatPoint.parse(m.text);
      if (p == null) continue;
      if (m.id != widget.initial && (m.from == 'me' || !seen.add(m.from))) {
        continue;
      }
      seen.add(m.from);
      entries.add((
        msg: m,
        point: p,
        name: m.from == 'me'
            ? t('meetingPoint')
            : widget.state.contact(m.from)?.name ?? m.from,
      ));
    }
    final target = entries.where((e) => e.msg.id == selected).firstOrNull;
    final from = origin;
    final fix = from == null || target == null
        ? null
        : direction(from, target.point);
    final distances = from == null
        ? <double>[]
        : [for (final e in entries) direction(from, e.point).meters];
    final radius = distances.fold<double>(100, math.max);
    final c = context.rc;
    final north = heading ?? 0;
    return RSheet(
      label: t('radar'),
      onDismiss: widget.close,
      children: [
        RSheetTitle(t('radar')),
        RSheetText(t('pointDisclaimer')),
        if (entries.isEmpty) RSheetText(t('noPoints')),
        if (entries.isNotEmpty) ...[
          RSeg<bool>(
            options: [(false, 'Radar'), (true, t('compass'))],
            value: target != null,
            onChanged: (v) =>
                setState(() => selected = v ? entries.first.msg.id : null),
          ),
          if (from != null) ...[
            Center(
              child: LayoutBuilder(
                builder: (_, constraints) {
                  final size = math.min(244.0, constraints.maxWidth);
                  return SizedBox.square(
                    dimension: size,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _Dial(
                              c,
                              fix == null ? 0 : north,
                              fix == null || fix.meters < 1
                                  ? null
                                  : fix.degrees - north,
                            ),
                          ),
                        ),
                        if (fix == null)
                          for (final e in entries)
                            Builder(
                              builder: (_) {
                                final pos = direction(from, e.point);
                                final r = pos.meters / radius * size * .39;
                                return Transform.translate(
                                  offset: Offset(
                                    math.sin(pos.degrees * _rad) * r,
                                    -math.cos(pos.degrees * _rad) * r,
                                  ),
                                  child: GestureDetector(
                                    onTap: () =>
                                        setState(() => selected = e.msg.id),
                                    child: Avatar(
                                      name: e.name,
                                      photo: widget.state
                                          .contact(e.msg.from)
                                          ?.avatar,
                                      size: 32,
                                    ),
                                  ),
                                );
                              },
                            ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Center(
              child: Text(
                fix == null
                    ? '${t("radius")} ${_distance(radius)}'
                    : '${target!.name} · ${_distance(fix.meters)} ${fix.meters < 1 ? "" : "· ${fix.degrees.round() % 360}°"}',
                style: rs(context, RipploText.rowLabel, c.accent),
              ),
            ),
            if (fix != null)
              RSheetText(t(heading == null ? 'northFixed' : 'holdFlat')),
            if (from.accuracy != null)
              RSheetText(t('gpsAccuracy', {'meters': from.accuracy})),
          ],
          if (error != null) RSheetText(t(error!)),
          if (waiting)
            RSheetText(t('gpsWaiting'))
          else
            RBtn(text: t('localFix'), onTap: _fix),
          for (final (i, e) in entries.indexed)
            RListRow(
              onTap: () => setState(() => selected = e.msg.id),
              children: [
                Avatar(
                  name: e.name,
                  photo: widget.state.contact(e.msg.from)?.avatar,
                  size: 36,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RListName(e.name),
                      Text(
                        e.msg.ts <= 0
                            ? t('unknownTime')
                            : DateTime.fromMillisecondsSinceEpoch(
                                e.msg.ts,
                              ).toLocal().toString().substring(0, 16),
                        style: rs(context, RipploText.sub, c.text2),
                      ),
                    ],
                  ),
                ),
                if (from != null)
                  Text(
                    _distance(distances[i]),
                    style: rs(context, RipploText.sub, c.accent),
                  ),
                if (e.msg.id == selected)
                  Lucide(LucideIcons.check, color: c.accent, size: 18),
              ],
            ),
          if (target != null) ...[
            RBtn(
              text: t('openMap'),
              kind: RBtnKind.ghost,
              onTap: target.point.open,
            ),
            const SizedBox(height: 8),
          ],
        ],
        RBtn(text: t('close'), kind: RBtnKind.ghost, onTap: widget.close),
      ],
    );
  }
}

class _Dial extends CustomPainter {
  _Dial(this.c, this.north, this.arrow);
  final RipploColors c;
  final double north;
  final double? arrow;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero), r = size.width * .48;
    final paint = Paint()..color = c.accentSoft;
    canvas.drawCircle(center, r, paint);
    paint
      ..style = PaintingStyle.stroke
      ..color = c.accent.withValues(alpha: .42);
    for (var i = 1; i <= 3; i++) {
      canvas.drawCircle(center, r * i / 3, paint);
    }
    for (var i = 0; i < 60; i++) {
      final a = (6 * i - north) * _rad;
      final v = Offset(math.sin(a), -math.cos(a));
      canvas.drawLine(
        center + v * r,
        center + v * r * (i % 5 == 0 ? .93 : .97),
        paint,
      );
      if (i % 15 == 0) {
        final labels = locale.value == 'ro' ? 'NESV' : 'NESW';
        final text = TextPainter(
          text: TextSpan(
            text: labels[i ~/ 15],
            style: TextStyle(
              fontFamily: debugFontFamily,
              color: i == 0 ? c.accent : c.text,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(
          canvas,
          center + v * r * .83 - text.size.center(Offset.zero),
        );
        text.dispose();
      }
    }
    paint
      ..style = PaintingStyle.fill
      ..color = c.accent;
    canvas.drawCircle(center, 5, paint);
    if (arrow != null) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(arrow! * _rad);
      canvas.drawPath(
        Path()
          ..moveTo(0, -r * .73)
          ..lineTo(r * .15, r * .09)
          ..lineTo(0, 0)
          ..lineTo(-r * .15, r * .09)
          ..close(),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Dial old) =>
      old.c != c || old.north != north || old.arrow != arrow;
}
