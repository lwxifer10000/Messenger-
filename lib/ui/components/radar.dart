import 'dart:math' as math;
import 'friend_dial.dart';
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
  final _gps = GpsRequest();
  final _heading = LocalCompass();
  ChatPoint? origin;
  bool waiting = false;
  String? error;
  String? selected;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    selected = widget.initial;
    origin = widget.initialOrigin;
    if (origin != null) _heading.start(origin);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _gps.cancel();
      _heading.stop();
      setState(() {
        waiting = false;
        origin = null;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gps.cancel();
    _heading.dispose();
    super.dispose();
  }

  Future<void> _fix() async {
    if (waiting) return;
    setState(() {
      waiting = true;
      error = null;
    });
    final fix = await _gps.read();
    if (!mounted || fix == null) return;
    setState(() {
      waiting = false;
      origin = fix.point;
      error = origin == null ? fix.error : null;
    });
    if (origin == null) {
      _heading.stop();
    } else {
      _heading.start(origin);
    }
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
    final uncertainty = math.max(1.0, from?.accuracy?.toDouble() ?? 1);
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
            FriendDial(
              radar: fix == null,
              compact: true,
              heading: _heading,
              selected: target?.msg.id,
              pins: [
                for (final e in entries)
                  (
                    id: e.msg.id,
                    label: e.name,
                    avatar: widget.state.contact(e.msg.from)?.avatar,
                    bearing: direction(from, e.point),
                  ),
              ],
              uncertainty: uncertainty,
              me: '',
              myPhoto: null,
              onPin: (id) => setState(() => selected = id),
            ),
            Center(
              child: Text(
                fix == null
                    ? '${t("radius")} ${_distance(radius)}'
                    : '${target!.name} · ${_distance(fix.meters)} ${fix.meters <= uncertainty ? "" : "· ${fix.degrees.round() % 360}°"}',
                style: rs(context, RipploText.rowLabel, c.accent),
              ),
            ),
            if (fix != null)
              ValueListenableBuilder<double?>(
                valueListenable: _heading,
                builder: (_, v, _) =>
                    RSheetText(t(v == null ? 'northFixed' : 'holdFlat')),
              ),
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
