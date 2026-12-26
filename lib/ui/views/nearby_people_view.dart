import '../../services/street_route.dart';
import '../components/radar.dart' show direction;
import '../components/location_sensors.dart'
    show ChatPoint, GpsRequest, RadarStream;
import '../components/chat_live_session.dart';
import 'dart:math' as math;
import '../components/location_sheet.dart'
    show chatAtlas, cachedChatAtlas, locationPin;
import '../components/offline_atlas.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show listEquals;

import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../data/bluetooth_references.dart';
import '../../crypto/contact_card_codec.dart';
import '../../translations.dart';
import '../../services/app_lock.dart';
import 'find_friend_view.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';
import '../../util/js_compat.dart';
import '../../util/coded_link_check.dart';

part 'live_contacts_map.dart';

const Map<String, String> _medium = {
  'ble': 'BLE',
  'lan': 'LAN',
  'wifi_direct': 'Wi-Fi Direct',
  'wifi-direct': 'Wi-Fi Direct',
  'wifidirect': 'Wi-Fi Direct',
  'aware': 'Wi-Fi Aware',
  'wifi-aware': 'Wi-Fi Aware',
  'multipeer': 'Multipeer',
  'l2cap': 'BLE',
  'lora': 'LoRa',
};

String _mediumName(Object? m) => _medium['$m'.toLowerCase()] ?? '$m';

String _linkName(Object? l) =>
    isCodedLink(l) ? 'BLE Coded' : _mediumName(l is Map ? l['medium'] : null);

class _Chip {
  const _Chip(this.name, this.active, this.dim);
  final String name;
  final bool active;
  final bool dim;
}

List<_Chip> _chips(Neighbor n) {
  final links = n['links'];
  final src = links is List && links.isNotEmpty
      ? links.cast<Object?>()
      : <Object?>[n];
  final linked = <String>[];
  for (final l in src) {
    final s = _linkName(l);
    if (!linked.contains(s)) linked.add(s);
  }
  final seenRaw = n['seen'];
  final seen = <String>[];
  if (seenRaw is List) {
    for (final m in seenRaw) {
      final s = _mediumName(m);
      if (!seen.contains(s) && !linked.contains(s)) seen.add(s);
    }
  }
  return [
    for (var i = 0; i < linked.length; i++) _Chip(linked[i], i == 0, false),
    for (final s in seen) _Chip(s, false, true),
  ];
}

String _clock(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  if (locale.value == 'ro') return '${two(d.hour)}:${two(d.minute)}';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

class _Up extends StatelessWidget {
  const _Up(this.dy, this.child);

  final double dy;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Transform.translate(offset: Offset(0, -dy), child: child);
}

class _Gap extends StatelessWidget implements Margined {
  const _Gap({required this.child, this.bottom = 0});

  final Widget child;
  final double bottom;

  @override
  double get marginTop => 0;

  @override
  double get marginBottom => bottom;

  @override
  Widget build(BuildContext context) => child;
}

class _LinkChip extends StatelessWidget {
  const _LinkChip(this.text, this.active);

  final String text;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: kChipPadX,
        vertical: kChipPadY,
      ),
      decoration: BoxDecoration(
        color: active ? c.ok.withValues(alpha: .105) : c.surface2,
        borderRadius: BorderRadius.circular(kRadiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: gapped([
          Text(text, style: rs(context, RipploText.chip, c.text2)),
          if (active)
            Lucide(LucideIcons.check, size: 12, strokeWidth: 2, color: c.ok),
        ], kChipGap),
      ),
    );
  }
}

class PeopleView extends StatefulWidget {
  const PeopleView({
    super.key,
    this.state,
    this.live = true,
    this.lock,
    this.references,
    this.openChat,
  });
  final AppLock? lock;
  final BluetoothReferences? references;
  final ValueChanged<String>? openChat;

  final RipploState? state;
  final bool live;

  @override
  State<PeopleView> createState() => _PeopleViewState();
}

class _PeopleViewState extends State<PeopleView> {
  int _mode = 0;

  void _switch(int mode) {
    setState(() => _mode = mode);
    _syncPolling();
  }

  Timer? _timer;

  RipploState get _state => widget.state ?? api.state;

  late final AppLifecycleListener _lifecycle;
  bool _current = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _syncPolling());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) != false;
    _syncPolling();
  }

  @override
  void didUpdateWidget(PeopleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPolling();
  }

  void _syncPolling() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!widget.live ||
        _mode != 0 ||
        !_current ||
        (state != null && state != AppLifecycleState.resumed)) {
      _timer?.cancel();
      _timer = null;
    } else if (_timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => _sync());
      _sync();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    if (_reading) return;
    _reading = true;
    final timer = _timer;
    try {
      final neighbors = await mesh.getNeighbors();
      if (!mounted || timer != _timer) return;
      for (final f in neighbors) {
        final cur = _state.neighbors
            .where((n) => n.node == f['node'])
            .firstOrNull;
        if (cur != null) {
          cur['links'] = f['links'];
          cur['seen'] = f['seen'];
        }
      }
    } catch (_) {
      // Retry on the next visible tick.
    } finally {
      _reading = false;
      if (mounted && _timer != null && timer != _timer) _sync();
    }
  }

  bool _isContact(String id) {
    final c = _state.contact(id);
    return c != null && c.request == null;
  }

  String? _request(String id) => _state.contact(id)?.request;

  String _nameOf(Neighbor n) {
    final card = n['card'];
    if (card is Map && truthy(card['name'])) return '${card['name']}';
    for (final k in _state.contacts.keys) {
      final c = _state.contact(k);
      if (c != null &&
          truthy(n.node) &&
          c['node'] == n.node &&
          c.request == null &&
          truthy(c.name)) {
        return c.name;
      }
    }
    return t('unknownPerson');
  }

  void _invite(Person p) {
    ui.confirm = ConfirmRequest(
      title: t('inviteTitle', {'name': p.name}),
      text: t('inviteText'),
      ok: t('invite'),
      onOk: () async {
        try {
          await api.invite(p);
          toast(t('inviteSent'));
        } catch (e) {
          final code = e is RipploError
              ? e.code
              : e is MeshError
              ? e.code
              : 'bad_link';
          toast(t('err_${truthy(code) ? code : 'bad_link'}'));
        }
      },
    );
  }

  Future<void> _accept(String id) async {
    try {
      await api.acceptRequest(id);
    } catch (e) {
      toast(
        e is RipploError
            ? e.message
            : e is MeshError
            ? e.message
            : '$e',
      );
    }
  }

  Widget _action(
    BuildContext context,
    String id, {
    required bool contact,
    VoidCallback? add,
  }) {
    final req = _request(id);
    if (contact) {
      return Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: context.rc.ok.withValues(alpha: .12),
        ),
        child: Lucide(
          LucideIcons.check,
          size: 20,
          color: context.rc.ok,
          semanticLabel: t('inContacts'),
        ),
      );
    }
    if (req == 'in') {
      return IntrinsicWidth(
        child: RBtn(
          sm: true,
          onTap: () => _accept(id),
          text: t('accept'),
          icon: LucideIcons.check,
          iconSize: 16,
        ),
      );
    }
    if (req == 'out' && !(_state.contact(id)?.inviteFailed ?? false)) {
      return RChip(t('invited'));
    }
    return IntrinsicWidth(
      child: RBtn(
        sm: true,
        onTap: add,
        text: req != null ? t('retry') : t('invite'),
        icon: req != null ? LucideIcons.refreshCw : LucideIcons.plus,
        iconSize: 16,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale, widget.lock]),
    builder: (context, _) {
      final s = _state;
      final c = context.rc;
      final refreshing = s.peopleRefreshing;
      final last = s.peopleRefreshedAt != 0 ? _clock(s.peopleRefreshedAt) : '–';
      final modes = _Gap(
        bottom: 12,
        child: _PeopleModes(mode: _mode, select: _switch),
      );
      if (_mode != 0) {
        return RPage(
          key: const ValueKey('friend'),
          keepClearOfBars: true,
          fadeEdges: false,
          children: [
            RHdr(
              children: [
                Expanded(
                  child: Text(t('people'), style: rs(context, RipploText.h1)),
                ),
                RIconBtn(
                  icon: LucideIcons.users,
                  label: t('friendList'),
                  onTap: () => _switch(0),
                ),
              ],
            ),
            modes,
            if (_mode == 2)
              ListenableBuilder(
                listenable: Listenable.merge([s, ChatLiveSession.of(s)]),
                builder: (context, _) => LiveContactsMap(
                  local: ChatLiveSession.of(s),
                  state: s,
                  visible:
                      _current &&
                      widget.lock?.locked != true &&
                      !s.lockedCall &&
                      s.call == null,
                ),
              )
            else
              FindFriendView(
                state: s,
                references: widget.live
                    ? api.core.bluetoothReferences
                    : widget.references,
                live: widget.live,
                lock: widget.lock,
                openChat: widget.openChat,
              ),
          ],
        );
      }
      return RPage(
        children: [
          RHdr(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(t('people'), style: rs(context, RipploText.h1)),
                    _Up(
                      1,
                      Text(
                        '${t('lastRefreshed', {'time': last})} ${t('nextTonight')}',
                        style: rs(context, RipploText.sub, c.text2),
                      ),
                    ),
                  ],
                ),
              ),
              RIconBtn(
                icon: LucideIcons.refreshCw,
                spin: refreshing,
                label: t('refresh'),
                onTap: refreshing ? null : () => fire(api.refreshPeople()),
              ),
            ],
          ),
          modes,
          _section(context, 'nearby', LucideIcons.waves, s.neighbors.length),
          RCard(
            children: [
              if (s.neighbors.isEmpty) _Up(1, REmpty(t('nobodyNearby'))),
              for (final n in s.neighbors) _nearbyRow(context, s, n),
            ],
          ),
          _section(context, 'inMesh', LucideIcons.radioTower, s.people.length),
          RCard(
            children: [
              if (s.people.isEmpty) _Up(1, REmpty(t('nobodyInMesh'))),
              for (final p in s.people) _personRow(context, s, p),
            ],
          ),
        ],
      );
    },
  );

  Widget _section(
    BuildContext context,
    String key,
    LucideData icon,
    int count,
  ) {
    final c = context.rc;
    return Padding(
      padding: EdgeInsets.only(top: key == 'nearby' ? 4 : 16, bottom: 8),
      child: Row(
        children: [
          Lucide(icon, size: 18, color: c.actionText),
          const SizedBox(width: 8),
          Expanded(child: RSection(t(key))),
          AnimatedSwitcher(
            duration: motion(context, kMotion),
            child: Container(
              key: ValueKey(count),
              decoration: BoxDecoration(
                color: c.action.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Text(
                '$count',
                style: rs(context, RipploText.labelLarge, c.actionText),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nearbyRow(BuildContext context, RipploState s, Neighbor n) {
    final card = n['card'];
    final cm = card is Map ? card : null;
    final cid = cm == null ? null : '${cm['id']}';
    final name = n.lora
        ? (n.loraName.isEmpty ? t('loraTitle') : n.loraName)
        : n.bridge
        ? t('bridge')
        : _nameOf(n);
    final chips = _chips(n);
    Widget? action;
    if (n.bridge) {
      action = const SizedBox.shrink();
    } else if (cid == null || cm == null) {
      action = RHint(t('waitingCard'));
    } else {
      action = _action(
        context,
        cid,
        contact: _isContact(cid),
        add: () => _invite(
          Person(
            s.map({
              'id': cid,
              'name': cm['name'],
              'card': cm['card'],
              'hops': 0,
            }),
          ),
        ),
      );
    }
    return RRow(
      children: [
        Avatar(
          name: name,
          photo: cid != null ? s.contact(cid)?.avatar : '',
          size: 40,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Up(1.75, RLabel(name)),
              SizedBox(
                height: 21.5,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 0.5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        for (final ch in chips)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Opacity(
                              opacity: ch.dim ? .55 : 1,
                              child: _LinkChip(ch.name, ch.active),
                            ),
                          ),
                        const SizedBox(width: 4),
                        Flexible(child: RHint('${n.kbps} kbps')),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        action,
      ],
    );
  }

  Widget _personRow(BuildContext context, RipploState s, Person p) => RRow(
    children: [
      Avatar(name: p.name, photo: s.contact(p.id)?.avatar, size: 40),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Up(1.75, RLabel(p.name)),
            SizedBox(
              height: 21.7,
              child: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 0.6),
                  child: RHint(t('hops', {'n': p.hops})),
                ),
              ),
            ),
          ],
        ),
      ),
      _action(
        context,
        p.id,
        contact: p.isContact || _isContact(p.id),
        add: () => _invite(p),
      ),
    ],
  );
}

class _PeopleModes extends StatelessWidget {
  const _PeopleModes({required this.mode, required this.select});
  final int mode;
  final ValueChanged<int> select;
  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final duration = motion(context, const Duration(milliseconds: 240));
    final labels = [t('friendList'), t('friendNearby'), t('chatLive')];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: c.outline,
        borderRadius: BorderRadius.circular(23),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (int i = 0; i < labels.length; i++)
              Expanded(
                child: Pressable(
                  label: labels[i],
                  selected: i == mode,
                  onTap: () => select(i),
                  radius: 19,
                  builder: (_, pressed) {
                    final on = i == mode;
                    final color = on ? c.onAction : c.text2;
                    return AnimatedScale(
                      scale: pressed ? 0.94 : 1,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: AnimatedContainer(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        constraints: const BoxConstraints(minHeight: 60),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(19),
                          color: on ? c.action : c.action.withValues(alpha: 0),
                          boxShadow: [
                            BoxShadow(
                              color: c.action.withValues(alpha: on ? 0.18 : 0),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedScale(
                              scale: on ? 1.12 : 1,
                              duration: duration,
                              child: Lucide(
                                const [
                                  LucideIcons.users,
                                  LucideData('ContactRadar', [
                                    6,
                                    12,
                                    12,
                                    10,
                                    10,
                                    0,
                                    12,
                                    12,
                                    1,
                                    19,
                                    5,
                                    0,
                                    17,
                                    12,
                                    4,
                                    5,
                                    5,
                                    0,
                                    1,
                                    1,
                                    12,
                                    7,
                                    6,
                                    12,
                                    12,
                                    .8,
                                    .8,
                                  ]),
                                  LucideIcons.foldedMap,
                                ][i],
                                color: color,
                                size: 21,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              labels[i],
                              textAlign: TextAlign.center,
                              style: rs(context, RipploText.labelLarge, color),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
