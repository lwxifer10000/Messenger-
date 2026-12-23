import 'dart:async';
import 'dart:math' as math;
import '../../util/js_compat.dart' as js;
import 'radio_metrics.dart' show radioDate;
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
    this.radio = false,
    super.key,
  });
  final List<Msg> messages;
  final RipploState state;
  final String initial;
  final VoidCallback close;
  final ChatPoint? initialOrigin;
  final bool radio;
  @override
  State<ChatRadar> createState() => _ChatRadarState();
}

class _ChatRadarState extends State<ChatRadar> with WidgetsBindingObserver {
  final _gps = GpsRequest();
  final _heading = LocalCompass();
  ChatPoint? origin;
  Timer? _refresh, _expire;
  void _cancelTimers() {
    _refresh?.cancel();
    _expire?.cancel();
  }

  // Refresh only an explicitly requested local fix while the radio dial
  // is open. Do not retain a stale bearing if the next fix takes too long.
  void _follow() {
    _cancelTimers();
    if (!widget.radio || origin == null) return;
    _refresh = Timer(const Duration(seconds: 5), () => _fix(refresh: true));
    _expire = Timer(const Duration(seconds: 15), () {
      setState(() {
        origin = null;
        waiting = true;
      });
      _heading.start();
    });
  }

  bool waiting = false, _reading = false;
  String? error;
  String? selected;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    selected = widget.initial;
    origin = widget.initialOrigin;
    if (origin != null || widget.radio) _heading.start(origin);
    _follow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _cancelTimers();
      _gps.cancel();
      _reading = false;
      _heading.stop();
      setState(() {
        waiting = false;
        origin = null;
      });
    } else if (state == AppLifecycleState.resumed &&
        widget.radio &&
        !_heading.active) {
      _heading.start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelTimers();
    _gps.cancel();
    _heading.dispose();
    super.dispose();
  }

  Future<void> _fix({bool refresh = false}) async {
    if (_reading) return;
    _reading = true;
    _refresh?.cancel();
    if (!refresh) {
      setState(() {
        waiting = true;
        error = null;
      });
    }
    final fix = await _gps.read();
    if (!mounted || fix == null) return;
    _reading = false;
    final hadFix = origin != null;
    setState(() {
      waiting = false;
      origin = fix.point;
      error = origin == null ? fix.error : null;
    });
    if (origin == null && !widget.radio) {
      _heading.stop();
    } else if (!hadFix || origin == null || !refresh) {
      _heading.start(origin);
    }
    _follow();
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
    final title = t(widget.radio ? 'radioBearing' : 'radar');
    final age = js.now() - (target?.msg.ts ?? 0);
    final stale =
        target != null && (target.msg.ts <= 0 || age < 0 || age > 7200000);
    return RSheet(
      label: title,
      onDismiss: widget.close,
      children: [
        RSheetTitle(title),
        RSheetText(t('pointDisclaimer')),
        if (widget.radio && target != null) ...[
          Text(
            t('radioSample', {'time': radioDate(target.msg.ts)}),
            style: rs(context, RipploText.sub, stale ? c.warn : c.text2),
          ),
          if (stale)
            Text(t('atlasOld'), style: rs(context, RipploText.sub, c.warn)),
        ],
        if (widget.radio &&
            selected != null &&
            (from == null || target == null)) ...[
          if (target == null) RSheetText(t('atlasNoPoint')),
          FriendDial(
            radar: false,
            compact: true,
            magnetic: from == null,
            heading: _heading,
            pins: const [],
            selected: null,
            uncertainty: uncertainty,
            me: '',
            myPhoto: null,
            onPin: (_) {},
          ),
          if (from == null) TurnHint(_heading, null),
          ValueListenableBuilder<double?>(
            valueListenable: _heading,
            builder: (_, v, _) =>
                RSheetText(t(v == null ? 'northFixed' : 'holdFlat')),
          ),
        ],
        if (entries.isEmpty && !widget.radio) RSheetText(t('noPoints')),
        if (entries.isNotEmpty) ...[
          RSeg<bool>(
            options: [(false, 'Radar'), (true, t('compass'))],
            value: selected != null,
            onChanged: (v) =>
                setState(() => selected = v ? entries.first.msg.id : null),
          ),
          if (from != null && (selected == null || target != null)) ...[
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
            if (fix != null && fix.meters > uncertainty)
              TurnHint(_heading, fix.degrees),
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
                        radioDate(e.msg.ts),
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
                  Lucide(LucideIcons.check, color: c.actionText, size: 18),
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
