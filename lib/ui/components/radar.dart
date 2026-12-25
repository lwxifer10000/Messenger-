import 'chat_live_session.dart';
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
    this.livePeer,
    this.localSession,
    this.radio = false,
    super.key,
  });
  final List<Msg> messages;
  final RipploState state;
  final String initial;
  final VoidCallback close;
  final ChatPoint? initialOrigin;
  final bool radio;
  final String? livePeer;
  final ChatLiveSession? localSession;
  @override
  State<ChatRadar> createState() => _ChatRadarState();
}

class _ChatRadarState extends State<ChatRadar> with WidgetsBindingObserver {
  final _gps = GpsRequest();
  final _heading = LocalCompass();
  ChatPoint? origin;
  Timer? _refresh, _expire;
  void _updateOrigin() {
    if (!mounted) return;
    if (widget.localSession?.active == false && !widget.radio) {
      _localOptInRequired = true;
      _heading.stop();
    }
    setState(() {});
  }

  void _cancelTimers() {
    _refresh?.cancel();
    _expire?.cancel();
  }

  // Refresh only an explicitly requested local fix while the radio dial
  // is open. Do not retain a stale bearing if the next fix takes too long.
  void _follow() {
    _cancelTimers();
    if (origin == null) return;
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
  bool _localOptInRequired = false;
  bool _foreground = true;
  String? error;
  String? selected;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    selected = widget.initial;
    origin = widget.initialOrigin;
    if (origin != null || widget.radio || widget.localSession?.active == true) {
      _heading.start(origin ?? widget.localSession?.latest);
    }
    widget.localSession?.addListener(_updateOrigin);
    _follow();
    if (!widget.radio &&
        origin == null &&
        widget.localSession?.active != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fix();
      });
    }
  }

  @override
  void didUpdateWidget(ChatRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localSession == widget.localSession) return;
    if (!widget.radio &&
        oldWidget.localSession != null &&
        widget.localSession?.active != true) {
      _localOptInRequired = true;
      _heading.stop();
    }
    oldWidget.localSession?.removeListener(_updateOrigin);
    widget.localSession?.addListener(_updateOrigin);
    if (widget.localSession?.active == true) {
      _localOptInRequired = false;
      _cancelTimers();
      _gps.cancel();
      waiting = _reading = false;
      origin = null;
      _heading.start(widget.localSession?.latest);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _cancelTimers();
      _gps.cancel();
      _reading = false;
      _heading.stop();
      setState(() {
        waiting = false;
        origin = null;
      });
    } else if (state == AppLifecycleState.resumed) {
      _foreground = true;
      if (_heading.active || _localOptInRequired) return;
      if (widget.radio || widget.localSession?.active == true) {
        _heading.start(widget.localSession?.latest);
      } else {
        _fix();
      }
    }
  }

  @override
  void dispose() {
    widget.localSession?.removeListener(_updateOrigin);
    WidgetsBinding.instance.removeObserver(this);
    _cancelTimers();
    _gps.cancel();
    _heading.dispose();
    super.dispose();
  }

  Future<void> _fix({bool refresh = false}) async {
    if (!_foreground || _reading || widget.localSession?.active == true) return;
    _localOptInRequired = false;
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
    final delay = _gps.retryDelay(error);
    if (!widget.radio && delay != null) {
      _refresh = Timer(delay, () => _fix());
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries =
        <({String id, String from, int ts, ChatPoint point, String name})>[];
    if (widget.livePeer case final peer?) {
      final c = widget.state.contact(peer);
      final pos = widget.state.livePositions.get(peer, c?.ik, js.now());
      if (pos != null && c != null && !c.conflict && c.request == null) {
        entries.add((
          id: peer,
          from: peer,
          ts: pos.timestamp,
          point: ChatPoint.checked(pos.lat, pos.lon, pos.accuracy)!,
          name: c.name,
        ));
      }
    }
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
        id: m.id,
        from: m.from,
        ts: m.ts,
        point: p,
        name: m.from == 'me'
            ? t('meetingPoint')
            : widget.state.contact(m.from)?.name ?? m.from,
      ));
    }
    final target = entries.where((e) => e.id == selected).firstOrNull;
    final from = widget.localSession?.active == true
        ? widget.localSession?.latest
        : origin;
    final fix = from == null || target == null
        ? null
        : direction(from, target.point);
    final distances = from == null
        ? <double>[]
        : [for (final e in entries) direction(from, e.point).meters];
    final radius = distances.fold<double>(100, math.max);
    final c = context.rc;
    final uncertainty = math.max(
      1.0,
      (from?.accuracy?.toDouble() ?? 1) + (target?.point.accuracy ?? 0),
    );
    final title = t(widget.radio ? 'radioBearing' : 'radar');
    final age = js.now() - (target?.ts ?? 0);
    final stale =
        target != null && (target.ts <= 0 || age < 0 || age > 7200000);
    return RSheet(
      label: title,
      onDismiss: widget.close,
      children: [
        RSheetTitle(title),
        RSheetText(
          t(
            widget.localSession?.active == true
                ? 'liveActive'
                : 'pointDisclaimer',
          ),
        ),
        if (widget.radio && target != null) ...[
          Text(
            t('radioSample', {'time': radioDate(target.ts)}),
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
          if (widget.radio)
            RSeg<bool>(
              options: [(false, 'Radar'), (true, t('compass'))],
              value: selected != null,
              onChanged: (v) =>
                  setState(() => selected = v ? entries.first.id : null),
            ),
          if (from != null && (selected == null || target != null)) ...[
            FriendDial(
              radar: !widget.radio || fix == null,
              compact: true,
              heading: _heading,
              selected: target?.id,
              pins: [
                for (final e in entries)
                  (
                    id: e.id,
                    label: e.name,
                    avatar: widget.state.contact(e.from)?.avatar,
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
          else if (widget.localSession?.active != true &&
              (widget.radio || error != null || _localOptInRequired))
            RBtn(
              text: t(
                widget.radio
                    ? 'localFix'
                    : _localOptInRequired
                    ? 'mapMe'
                    : 'retry',
              ),
              onTap: _fix,
            ),
          for (final (i, e) in entries.indexed)
            RListRow(
              onTap: () => setState(() => selected = e.id),
              children: [
                Avatar(
                  name: e.name,
                  photo: widget.state.contact(e.from)?.avatar,
                  size: 36,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RListName(e.name),
                      Text(
                        radioDate(e.ts),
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
                if (e.id == selected)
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
