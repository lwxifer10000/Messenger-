import 'dart:async';
import '../../util/js_compat.dart' as js;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../core/messenger_core.dart' show Core;
import '../../data/bluetooth_references.dart';
import '../../services/app_lock.dart';
import '../../translations.dart';
import '../components/chat_tools.dart' show groupMemberName;
import '../components/friend_dial.dart';
import '../components/bluetooth_radar.dart';
import '../components/location_sheet.dart';
import '../components/radar.dart' show direction;
import '../shared_widgets.dart';
import '../ui_request_state.dart';

typedef SharedPin = ({String from, String name, ChatPoint point, int time});

/// One latest explicit geo message per participant, scoped to the chosen
/// conversation. Never infer a bearing from Bluetooth or network quality.
List<SharedPin> sharedPins(RipploState state, Chat chat) {
  final entries = <String, SharedPin>{};
  for (final m in state.msgs(chat.id) ?? const <Msg>[]) {
    final from = m.from;
    if (m.unsent ||
        m.att != null ||
        m.chatId != chat.id ||
        from == 'system' ||
        m['reaction'] != null ||
        m.status == 'failed' ||
        (from != 'me' &&
            (chat.type == 'group'
                ? chat.members?.contains(from) != true
                : from != chat.id))) {
      continue;
    }
    final point = ChatPoint.parse(m.text);
    if (point == null || (entries[from]?.time ?? 0) > m.ts) continue;
    final name = from == 'me'
        ? t('meetingPoint')
        : chat.type == 'group'
        ? groupMemberName(state, chat, from)
        : state.contact(from)?.name ?? chat.name;
    entries[from] = (from: from, name: name, point: point, time: m.ts);
  }
  return entries.values.toList()..sort((a, b) => b.time.compareTo(a.time));
}

List<SharedPin> livePins(
  RipploState state,
  List<Chat> chats,
  ChatPoint? origin,
) {
  final pins = <SharedPin>[];
  for (final chat in chats) {
    final c = state.contact(chat.id);
    if (chat.type != 'direct' ||
        chat.vaultHidden ||
        chat.excluded ||
        chat['archived'] == true ||
        c == null ||
        c.ik == null ||
        c.conflict ||
        c.request != null) {
      continue;
    }
    final fix = state.livePositions.get(chat.id, c.ik, js.now());
    if (fix == null) continue;
    final point = ChatPoint.checked(fix.lat, fix.lon, fix.accuracy);
    if (point != null) {
      pins.add((
        from: chat.id,
        name: c.name.isEmpty ? chat.name : c.name,
        point: point,
        time: fix.timestamp,
      ));
    }
  }
  if (origin != null) {
    pins.sort(
      (a, b) => direction(
        origin,
        a.point,
      ).meters.compareTo(direction(origin, b.point).meters),
    );
  }
  return pins;
}

String _distance(double meters) => meters < 1000
    ? '${meters.round()} m'
    : '${(meters / 1000).toStringAsFixed(2)} km';

String _date(int ms, {bool seconds = false}) {
  if (ms <= 0 || ms > 8640000000000000) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int i) => i.toString().padLeft(2, '0');
  return '${two(d.day)}.${two(d.month)}.${d.year} · ${two(d.hour)}:${two(d.minute)}${seconds ? ':${two(d.second)}' : ''}';
}

class FindFriendView extends StatefulWidget {
  const FindFriendView({
    super.key,
    required this.state,
    required this.live,
    required this.radar,
    required this.showCompass,
    this.openChat,
    this.lock,
    this.references,
    this.core,
  });
  final Core? core;
  final RipploState state;
  final bool live, radar;
  final VoidCallback showCompass;
  final ValueChanged<String>? openChat;
  final AppLock? lock;
  final BluetoothReferences? references;

  @override
  State<FindFriendView> createState() => _FindFriendViewState();
}

class _FindFriendViewState extends State<FindFriendView>
    with WidgetsBindingObserver {
  Core get _core => widget.core ?? api.core;
  final _gps = GpsRequest();
  final _heading = LocalCompass();
  bool _all = false;
  ({String id, String ik})? _sharing;
  Timer? _deadline;
  ConfirmRequest? _consent;
  int _revision = 0;
  int? _sendingRevision;
  void _overview() {
    _load++;
    _all = true;
    _bluetooth = false;
    _chatId = null;
    _selected = null;
    if (_origin != null) {
      final first = livePins(state, _chats, _origin).firstOrNull;
      if (first != null) _select(first);
    }
    _loading = _loadFailed = false;
    _error = null;
    _syncNorth();
  }

  void _askShare(Chat chat) {
    final id = chat.id;
    final identity = state.contact(id)?.ik;
    if (identity == null || !_enabled || !widget.live) return;
    late final ConfirmRequest request;
    request = ConfirmRequest(
      title: t('liveShare'),
      text: t('liveConsent', {'name': _name(chat)}),
      ok: t('liveShare'),
      onOk: () {
        if (_consent != request) return;
        _consent = null;
        if (!mounted ||
            !_enabled ||
            _chatId != id ||
            state.contact(id)?.ik != identity ||
            !_core.canSharePosition(id) ||
            _sharing != null) {
          return;
        }
        setState(() {
          _sharing = (id: id, ik: identity);
          _revision++;
          _deadline = Timer(const Duration(minutes: 15), () {
            if (mounted) setState(_stop);
          });
        });
        if (!_waiting) unawaited(_locate());
      },
    );
    _consent = request;
    ui.confirm = request;
  }

  void _endShare() {
    final pending = _consent;
    _consent = null;
    if (pending != null && pending == ui.confirm) {
      // The view may be disposing while the route is being rebuilt.
      scheduleMicrotask(() {
        if (pending == ui.confirm) ui.confirm = null;
      });
    }
    _deadline?.cancel();
    final peer = _sharing;
    if (peer == null) return;
    _sharing = null;
    _revision++;
    unawaited(_publish(peer, null));
  }

  Future<void> _publish(({String id, String ik}) peer, ChatPoint? point) async {
    final rev = _revision;
    final stop = point == null;
    if (!stop && _sendingRevision == rev) return;
    if (!stop) _sendingRevision = rev;
    bool valid() =>
        rev == _revision &&
        (stop ||
            (mounted &&
                _enabled &&
                _sharing == peer &&
                (_all || _chatId == peer.id)));
    var sent = false;
    try {
      sent = await _core.sharePosition(
        peer.id,
        peer.ik,
        active: valid,
        timestamp: js.now(),
        point: point == null
            ? null
            : (lat: point.lat, lon: point.lon, accuracy: point.accuracy!),
      );
    } catch (_) {
      sent = false;
    } finally {
      if (!stop && _sendingRevision == rev) _sendingRevision = null;
    }
    if (!stop && valid() && !sent) {
      setState(() {
        _stop();
        _error = 'liveUnavailable';
      });
    }
  }

  bool _bluetooth = false, _hasHeading = false, _visible = true;
  String? _chatId, _error;
  ({String from, int time})? _selected;
  ChatPoint? _origin;
  bool _waiting = false,
      _loading = false,
      _loadFailed = false,
      _current = false;
  int _session = 0, _load = 0;
  Timer? _timer, _expiry;
  RipploState get state => widget.state;
  bool get _enabled =>
      _visible && _current && widget.lock?.locked != true && state.call == null;

  List<Chat> get _chats => [
    for (final chat in state.chats)
      if (!chat.vaultHidden &&
          chat['archived'] != true &&
          (chat.type == 'group' ||
              (chat.type == 'direct' && _accepted(chat.id))))
        chat,
  ];
  bool _accepted(String id) {
    final contact = state.contact(id);
    return contact != null && contact.request == null && !contact.conflict;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.lock?.addListener(_checkVisibility);
    final first = _chats.firstOrNull;
    _bluetooth =
        first == null ||
        visibleBluetoothPeers(state).values.any((p) => p.linked);
    if (livePins(state, _chats, null).isNotEmpty) {
      _all = true;
      _bluetooth = false;
    } else if (!_bluetooth && first != null) {
      _choose(first);
    }
    _heading.addListener(_headingChanged);
  }

  void _syncNorth() {
    if (!_enabled) {
      _stop();
    } else if (_origin == null && !_bluetooth) {
      if (widget.radar || (!_all && _chatId == null)) {
        _heading.stop();
      } else if (!_heading.active) {
        _heading.start();
      }
    }
  }

  void _headingChanged() {
    final available = _heading.value != null;
    if (_hasHeading != available && mounted && _origin != null) {
      setState(() => _hasHeading = available);
    }
  }

  void _chooseBluetooth() {
    _all = false;
    _stop();
    _load++;
    _chatId = null;
    _selected = null;
    _error = null;
    _bluetooth = true;
  }

  void _select(SharedPin pin) {
    _selected = (from: pin.from, time: pin.time);
  }

  SharedPin? _defaultPin(Chat? chat, List<SharedPin> pins) {
    if (chat?.type == 'direct') {
      final peer = pins.where((p) => p.from == chat!.id).firstOrNull;
      if (peer != null) return peer;
    }
    return pins.firstOrNull;
  }

  // Open the accepted contact's own last shared position. Never substitute
  // a newer point sent by me or a different conversation.
  Future<void> _navigate(Chat chat) async {
    if (!_enabled || !_bluetooth) return;
    final token = ++_load;
    final session = _session;
    setState(() {
      _bluetooth = false;
      _chatId = chat.id;
      _selected = (from: chat.id, time: 0);
      _error = null;
      _loadFailed = false;
      _loading = widget.live;
    });
    widget.showCompass();
    if (widget.live) await _read(chat.id, token);
    if (!mounted ||
        !_enabled ||
        _bluetooth ||
        token != _load ||
        session != _session ||
        _loadFailed ||
        _chatId != chat.id ||
        _selected?.from != chat.id ||
        !_accepted(chat.id)) {
      return;
    }
    final pin = sharedPins(
      state,
      chat,
    ).where((p) => p.from == chat.id).firstOrNull;
    if (pin != null) {
      _select(pin);
      await _locate();
    }
  }

  void _choose(Chat chat) {
    if (chat.id == _chatId && !_loadFailed) return;
    _endShare();
    _all = false;
    _error = null;
    _bluetooth = false;
    _chatId = chat.id;
    _selected = null;
    _loadFailed = false;
    _loading = widget.live;
    if (widget.live) unawaited(_read(chat.id, ++_load));
    _syncNorth();
  }

  Future<void> _read(String id, int token) async {
    var failed = false;
    try {
      await _core.loadMessages(id);
    } catch (_) {
      failed = true;
    }
    if (!mounted || token != _load) return;
    setState(() {
      _loading = false;
      _loadFailed = failed;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) != false;
    _syncNorth();
  }

  @override
  void didUpdateWidget(FindFriendView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lock != widget.lock) {
      oldWidget.lock?.removeListener(_checkVisibility);
      widget.lock?.addListener(_checkVisibility);
    }
    if ((oldWidget.live && !widget.live) ||
        oldWidget.state != state ||
        oldWidget.core != widget.core) {
      _stop();
    }
    if (_sharing case final peer?) {
      if (state.contact(peer.id)?.ik != peer.ik ||
          !_core.canSharePosition(peer.id)) {
        _stop();
      }
    }
    if (_all && _origin != null && _selected == null) {
      final first = livePins(state, _chats, _origin).firstOrNull;
      if (first != null) _select(first);
    }
    if (!_bluetooth && _chatId != null) {
      final chat = _chats.where((c) => c.id == _chatId).firstOrNull;
      if (chat == null) {
        _stop();
        _load++;
        _loading = _loadFailed = false;
        _chatId = _error = null;
        _selected = null;
      } else if (_selected case final choice?) {
        // After a newer pin is displayed, never silently go backwards if
        // the member retracts it. An explicit tap can still select an old pin.
        for (final p in sharedPins(state, chat)) {
          if (p.from == choice.from && p.time > choice.time) _select(p);
        }
      }
    }
    _syncNorth();
  }

  void _checkVisibility() {
    if (mounted) {
      setState(_syncNorth);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android briefly becomes inactive while asking for location permission.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      setState(() {
        _visible = false;
        _stop();
      });
    } else if (state == AppLifecycleState.resumed && !_visible) {
      setState(() {
        _visible = true;
        _syncNorth();
      });
    }
  }

  void _stop() {
    _endShare();
    if (_waiting || _origin != null || _heading.active) {
      _session++;
      _timer?.cancel();
      _expiry?.cancel();
      _gps.cancel();
      _origin = null;
      _hasHeading = false;
      _heading.stop();
      _waiting = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.lock?.removeListener(_checkVisibility);
    _stop();
    _heading.removeListener(_headingChanged);
    _heading.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    if (_waiting || !_enabled || _bluetooth || (!_all && _chatId == null)) {
      return;
    }
    if (!_all && _selected == null) {
      final chat = _chats.where((c) => c.id == _chatId).firstOrNull;
      if (chat == null) return;
      final pin = _defaultPin(chat, sharedPins(state, chat));
      if (pin != null) _select(pin);
    }
    final token = ++_session;
    setState(() {
      _waiting = true;
      _error = null;
    });
    final fix = await _gps.read();
    if (!mounted || token != _session || !_enabled || fix == null) return;
    final point = fix.point;
    final error = fix.error;
    if (point == null) {
      setState(() {
        _stop();
        _error = error;
        _syncNorth();
      });
      return;
    }
    final start = _origin == null;
    setState(() {
      _origin = point;
      if (_all && _selected == null) {
        final first = livePins(state, _chats, point).firstOrNull;
        if (first != null) _select(first);
      }
      _waiting = false;
    });
    if (start) _heading.start(point);
    if (_sharing case final peer?) unawaited(_publish(peer, point));
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 5), _locate);
    _expiry?.cancel();
    _expiry = Timer(const Duration(seconds: 15), () {
      // Keep the new request alive, but hide the old position while waiting.
      if (!mounted || !identical(_origin, point)) return;
      setState(() {
        _origin = null;
        _hasHeading = false;
        _heading.stop();
        _syncNorth();
      });
    });
  }

  String _name(Chat chat) => chat.name.isNotEmpty
      ? chat.name
      : state.contact(chat.id)?.name ?? t('groupMember');
  String? _photo(String id) =>
      id == 'me' ? state.profile?.avatar : state.contact(id)?.avatar;
  bool _canPost(Chat chat) => chat.canPost(state.profile?.ripploId);

  Future<void> _share(Chat chat) async {
    if (!_enabled || !_canPost(chat)) return;
    final name = _name(chat);
    final members = chat.members?.toList();
    ui.hideTabs = true;
    ChatPoint? point;
    try {
      point = await showGeneralDialog<ChatPoint>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0x00000000),
        transitionDuration: Duration.zero,
        pageBuilder: (ctx, _, _) => AttachmentSheet(
          recipient: name,
          locationOnly: true,
          pickMedia: () {},
          dismiss: () => Navigator.pop(ctx),
          sendPoint: (p) => Navigator.pop(ctx, p),
        ),
      );
    } finally {
      ui.hideTabs = false;
    }
    if (!mounted || point == null || !widget.live) return;
    if (!_visible ||
        state.call != null ||
        _chatId != chat.id ||
        widget.lock?.locked == true ||
        !_chats.contains(chat) ||
        !_canPost(chat) ||
        name != _name(chat) ||
        !listEquals(members, chat.members)) {
      toast(t('status_failed'));
      return;
    }
    try {
      await _core.sendText(chat.id, point.message);
      if (mounted) {
        if (_chatId == chat.id) {
          final own = sharedPins(
            state,
            chat,
          ).where((p) => p.from == 'me').firstOrNull;
          if (own != null) setState(() => _select(own));
        }
        toast(t('friendQueued'));
      }
    } catch (_) {
      if (mounted) toast(t('status_failed'));
    }
  }

  Widget _chip(Chat chat) {
    final c = context.rc;
    final on = chat.id == _chatId;
    final name = _name(chat);
    return Semantics(
      selected: on,
      button: true,
      child: GestureDetector(
        onTap: () => setState(() => _choose(chat)),
        child: AnimatedContainer(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          constraints: const BoxConstraints(minHeight: kBtnMin),
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
          decoration: c.choice(selected: on, radius: kRadiusPill),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Avatar(
                name: name,
                group: chat.type == 'group',
                photo: chat.type == 'group' ? chat.groupPhoto : _photo(chat.id),
                size: 32,
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 145),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: rs(
                    context,
                    RipploText.labelLarge,
                    on ? c.onAction : c.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final chats = _chats;
    final chat = chats.where((ch) => ch.id == _chatId).firstOrNull;
    final live = livePins(state, chats, _origin);
    final pins = _all
        ? live
        : chat == null
        ? <SharedPin>[]
        : sharedPins(state, chat);
    if (!_all && _origin != null) {
      pins.sort(
        (a, b) => direction(
          _origin!,
          a.point,
        ).meters.compareTo(direction(_origin!, b.point).meters),
      );
    }
    final choice = _selected;
    final target = choice == null
        ? (_all && _origin == null ? null : _defaultPin(chat, pins))
        : pins
              .where((p) => p.from == choice.from && p.time >= choice.time)
              .firstOrNull;
    final missing =
        choice != null &&
        choice.time > 0 &&
        (_all || chat != null) &&
        target == null &&
        !_loading;
    final origin = _origin;
    final accuracy = math.max(
      1.0,
      (origin?.accuracy?.toDouble() ?? 1) + (target?.point.accuracy ?? 0),
    );
    final fix = origin == null || target == null
        ? null
        : direction(origin, target.point);
    final marks = <DialPin>[
      if (origin != null)
        for (final p in pins)
          (
            id: p.from,
            label: p.name,
            avatar: _photo(p.from),
            bearing: direction(origin, p.point),
          ),
    ];
    final scale = marks.fold<double>(
      100,
      (r, p) => math.max(r, p.bearing.meters),
    );
    final title = missing
        ? t('friendPointGone')
        : fix == null
        ? (target?.name ?? t(_all ? 'livePeople' : 'meetingPoint'))
        : fix.meters <= accuracy
        ? t('friendRange')
        : t('friendDistance', {'distance': _distance(fix.meters)});
    final bearing = fix != null && fix.meters > accuracy
        ? "${t('friendHeading').split(',')[(fix.degrees / 45).round() % 8]} · ${fix.degrees.round() % 360}°"
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Pressable(
                  onTap: () => setState(_overview),
                  selected: _all,
                  builder: (_, down) => AnimatedContainer(
                    duration: motion(context, kMotion),
                    curve: kMotionCurve,
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: c.choice(
                      selected: _all || down,
                      radius: kRadiusPill,
                    ),
                    child: Row(
                      children: [
                        Lucide(
                          LucideIcons.pulse,
                          size: 20,
                          color: _all || down ? c.onAction : c.actionText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${t("livePeople")} · ${live.length}',
                          style: rs(
                            context,
                            RipploText.labelLarge,
                            _all || down ? c.onAction : c.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Semantics(
                selected: _bluetooth,
                button: true,
                child: GestureDetector(
                  onTap: () => setState(_chooseBluetooth),
                  child: AnimatedContainer(
                    duration: motion(context, kMotion),
                    curve: kMotionCurve,
                    constraints: const BoxConstraints(minHeight: kBtnMin),
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: c.choice(
                      selected: _bluetooth,
                      radius: kRadiusPill,
                    ),
                    child: Row(
                      children: [
                        Lucide(
                          LucideIcons.bluetooth,
                          size: 20,
                          color: _bluetooth ? c.onAction : c.actionText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Bluetooth',
                          style: rs(
                            context,
                            RipploText.labelLarge,
                            _bluetooth ? c.onAction : c.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              for (final ch in chats) _chip(ch),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_bluetooth)
          BluetoothRadar(
            key: ValueKey(state.profile?.ripploId),
            references: widget.references,
            state: state,
            radar: widget.radar,
            active: _enabled,
            showCompass: widget.showCompass,
            directions: (id) {
              final direct = chats
                  .where((c) => c.type == 'direct' && c.id == id)
                  .firstOrNull;
              if (direct == null) return null;
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: RBtn(
                  text: t('gpsBearing'),
                  icon: locationPin,
                  onTap: () => _navigate(direct),
                ),
              );
            },
          )
        else ...[
          if (widget.live &&
              (_sharing != null ||
                  (chat != null &&
                      chat.type == 'direct' &&
                      _core.canSharePosition(chat.id))))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RBtn(
                icon: LucideIcons.pulse,
                kind: _sharing == null ? RBtnKind.ghost : RBtnKind.danger,
                text: _sharing == null
                    ? t('liveShare')
                    : t('liveStop', {
                        'name': state.contact(_sharing!.id)?.name ?? '',
                      }),
                onTap: () =>
                    _sharing == null ? _askShare(chat!) : setState(_stop),
              ),
            ),
          if (origin != null || _waiting)
            Container(
              decoration: c.panel(featured: true),
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: Row(
                children: [
                  Lucide(locationPin, color: c.actionText, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t(
                        origin == null
                            ? 'gpsWaiting'
                            : _sharing != null
                            ? 'liveActive'
                            : 'friendLocal',
                      ),
                      style: rs(context, RipploText.bodySmall),
                    ),
                  ),
                  RIconBtn(
                    icon: LucideIcons.x,
                    size: 20,
                    label: t('friendStop'),
                    onTap: () => setState(_stop),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          FriendDial(
            live: _all,
            radar: widget.radar,
            active: _enabled,
            heading: _heading,
            pins: marks,
            selected: target?.from,
            uncertainty: accuracy,
            me: state.profile?.name ?? '',
            myPhoto: state.profile?.avatar,
            onPin: (id) {
              setState(() => _select(pins.firstWhere((p) => p.from == id)));
              widget.showCompass();
            },
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: rs(
              context,
              RipploText.headlineMedium,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          if (fix != null)
            Text(
              [
                target!.name,
                if (bearing.isNotEmpty) bearing,
                if (widget.radar) "${t('radius')} ${_distance(scale)}",
              ].join(' · '),
              textAlign: TextAlign.center,
              style: rs(context, RipploText.bodyMedium),
            ),
          if (!_all && !widget.radar) ...[
            if (origin == null || (fix != null && fix.meters > accuracy))
              TurnHint(_heading, fix?.degrees),
            if (target != null)
              Text(
                t('friendPin', {'time': _date(target.time)}),
                textAlign: TextAlign.center,
                style: rs(context, RipploText.sub, c.text2),
              ),
          ],
          if (_all && target != null) ...[
            if (fix != null && fix.meters > accuracy)
              TurnHint(_heading, fix.degrees),
            RHint(
              t('liveFix', {
                'time': _date(target.time, seconds: true),
                'meters': target.point.accuracy!,
              }),
            ),
          ],
          const SizedBox(height: 5),
          Text(
            t(
              _error ??
                  (_loading
                      ? 'friendLoading'
                      : _loadFailed
                      ? 'friendError'
                      : _all && pins.isEmpty
                      ? 'liveEmpty'
                      : _all && missing
                      ? 'friendPickPoint'
                      : _all && origin == null
                      ? (_sharing != null ? 'gpsWaiting' : 'liveLocal')
                      : _all
                      ? (_heading.value == null ? 'northFixed' : 'holdFlat')
                      : chats.isEmpty
                      ? 'friendEmpty'
                      : chat == null
                      ? 'friendInfo'
                      : pins.isEmpty || (choice?.time == 0 && target == null)
                      ? 'friendNeedPoint'
                      : missing
                      ? 'friendPickPoint'
                      : origin == null
                      ? (_sharing != null ? 'gpsWaiting' : 'friendInfo')
                      : _heading.value == null
                      ? 'northFixed'
                      : 'holdFlat'),
            ),
            textAlign: TextAlign.center,
            style: rs(
              context,
              RipploText.sub,
              _error != null ? c.warn : c.text2,
            ),
          ),
          if (origin?.accuracy != null)
            Text(
              t('gpsAccuracy', {'meters': origin!.accuracy!}),
              textAlign: TextAlign.center,
              style: rs(context, RipploText.sub, c.text2),
            ),
          const SizedBox(height: 10),
          if ((chat != null || _all) && origin == null && !_waiting)
            RBtn(
              text: t(_error == null ? 'friendStart' : 'retry'),
              icon: locationPin,
              onTap: _locate,
            ),
          if (chat != null || (_all && pins.isNotEmpty)) ...[
            const SizedBox(height: 8),
            RCard(
              marginBottom: 8,
              children: [
                for (final p in pins)
                  RRow(
                    onTap: () {
                      setState(() => _select(p));
                      widget.showCompass();
                    },
                    children: [
                      Avatar(name: p.name, photo: _photo(p.from), size: 38),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            RLabel(p.name),
                            RHint(
                              [
                                if (origin != null)
                                  _distance(direction(origin, p.point).meters),
                                if (_all)
                                  t('livePeople')
                                else
                                  t('friendPin', {'time': _date(p.time)}),
                              ].join(' · '),
                            ),
                          ],
                        ),
                      ),
                      if (target == p)
                        Lucide(
                          LucideIcons.check,
                          color: c.actionText,
                          size: 20,
                        ),
                      RIconBtn(
                        icon: LucideIcons.foldedMap,
                        label: t('openMap'),
                        size: 22,
                        onTap: p.point.open,
                      ),
                    ],
                  ),
                if (chat != null && _canPost(chat))
                  REntry(
                    locationPin,
                    t(
                      pins.any((p) => p.from == 'me')
                          ? 'friendChange'
                          : 'friendSet',
                    ),
                    opens: true,
                    onTap: () => _share(chat),
                  ),
                if (chat != null && widget.openChat != null)
                  REntry(
                    LucideIcons.messageCircle,
                    t('friendChat'),
                    opens: true,
                    onTap: () => widget.openChat!(chat.id),
                  ),
              ],
            ),
            if (!_all && pins.isNotEmpty)
              Text(
                t('friendStatic'),
                style: rs(context, RipploText.sub, c.text2),
              ),
          ],
        ],
      ],
    );
  }
}
