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
import '../components/call_controls.dart';

part 'live_contacts_map.dart';

const _radarIcon = LucideData('ContactRadar', [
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
]);

String _clock(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  if (locale.value == 'ro') return '${two(d.hour)}:${two(d.minute)}';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

class PeopleView extends StatefulWidget {
  const PeopleView({
    super.key,
    this.state,
    this.live = true,
    this.lock,
    this.references,
    this.openChat,
    this.openProfile,
  });
  final ValueChanged<String>? openProfile;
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
    FocusScope.of(context).unfocus();
    setState(() => _mode = mode);
    _syncPolling();
  }

  Timer? _timer;
  Timer? _neighborBurst;
  Timer? _burstCooldown;
  Unsub? _offNeighbor;

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
    _burstCooldown?.cancel();
    _burstCooldown = null;
    _neighborBurst?.cancel();
    _neighborBurst = null;
    _offNeighbor?.call();
    _offNeighbor = null;
  }

  RipploState get _state => widget.state ?? api.state;

  late final AppLifecycleListener _lifecycle;
  bool _current = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _state.addListener(_policy);
    widget.lock?.addListener(_syncPolling);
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
    if (oldWidget.state != widget.state) {
      (oldWidget.state ?? api.state).removeListener(_policy);
      _stopPolling();
      _state.addListener(_policy);
    }
    if (oldWidget.lock != widget.lock) {
      oldWidget.lock?.removeListener(_syncPolling);
      widget.lock?.addListener(_syncPolling);
    }
    _syncPolling();
  }

  bool _disabled = false;

  void _policy() {
    if (_disabled != (_state.settings.maximum || _state.settings.nearbyOff)) {
      _syncPolling();
    }
  }

  void _syncPolling() {
    _disabled = _state.settings.maximum || _state.settings.nearbyOff;
    final state = WidgetsBinding.instance.lifecycleState;
    if (_disabled || !widget.live ||
        _mode != 1 ||
        widget.lock?.locked == true ||
        !_current ||
        (state != null && state != AppLifecycleState.resumed)) {
      _stopPolling();
    } else if (_timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (_neighborBurst == null && _burstCooldown == null) _sync();
      });
      _offNeighbor = mesh.on('neighbor', (_) {
        if (_timer == null || _neighborBurst != null) return;
        // Deliver the first change promptly. Bound sustained discovery bursts
        // without dropping the trailing refresh or polling while hidden.
        final delay = _burstCooldown == null ? 350 : 1500;
        _neighborBurst = Timer(Duration(milliseconds: delay), () {
          _neighborBurst = null;
          if (!mounted || _timer == null) return;
          _burstCooldown?.cancel();
          _burstCooldown = Timer(const Duration(milliseconds: 1500), () {
            _burstCooldown = null;
          });
          _sync();
        });
      });
      _sync();
    }
  }

  @override
  void dispose() {
    _state.removeListener(_policy);
    _stopPolling();
    widget.lock?.removeListener(_syncPolling);
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    if (_timer == null || _reading || _state.settings.maximum || _state.settings.nearbyOff) return;
    _reading = true;
    final timer = _timer;
    try {
      final neighbors = await mesh.getNeighbors().timeout(const Duration(seconds: 8));
      if (!mounted || timer != _timer || _state.settings.maximum ||
          _state.settings.nearbyOff) {
        return;
      }
      final byNode = {for (final n in _state.neighbors) n.node: n};
      for (final f in neighbors) {
        final cur = byNode[f['node']];
        if (cur != null) {
          if (cur['links'] != f['links']) cur['links'] = f['links'];
          if (cur['seen'] != f['seen']) cur['seen'] = f['seen'];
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

  bool _searching = false;
  String _query = '';
  bool _dialing = false;
  String _tr(String ro, String en) => locale.value == 'ro' ? ro : en;

  bool _visible(Contact peer) =>
      identical(_state.contact(peer.id), peer) &&
      !_state.hidesChat(peer.id) &&
      widget.lock?.locked != true &&
      ModalRoute.of(context)?.isCurrent != false;

  Future<void> _call(Contact peer, bool video) async {
    if (!widget.live || _dialing || !_visible(peer)) return;
    final core = api.core;
    final db = core.dbOrNull;
    bool valid() =>
        mounted &&
        _visible(peer) &&
        identical(db, core.dbOrNull) &&
        _state.call == null &&
        core.canCall(peer);
    if (!valid()) return;
    _dialing = true;
    try {
      if (!valid()) return;
      if (video) {
        await core.startVideoCall(peer.id);
      } else {
        await core.startCall(peer.id);
      }
    } catch (e) {
      if (mounted && _visible(peer)) {
        toast(t(e is RipploError ? 'err_${e.code}' : 'err_call_unsupported'));
      }
    } finally {
      _dialing = false;
    }
  }

  Future<String?> _menu(List<(LucideData, String, String)> items) =>
      showGeneralDialog<String>(
        context: context,
        barrierDismissible: true,
        barrierLabel: t('close'),
        barrierColor: const Color(0x66000000),
        transitionDuration: motion(context, const Duration(milliseconds: 180)),
        pageBuilder: (ctx, _, _) => SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.all(14),
              constraints: const BoxConstraints(maxWidth: 480),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: ctx.rc.panel(floating: true),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (icon, label, id) in items)
                      RMenuAction(
                        icon: icon,
                        label: label,
                        onTap: () => Navigator.pop(ctx, id),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> _options(Contact peer) async {
    final starred = peer['favorite'] == true;
    final chat = _state.chats.where((c) => c.id == peer.id).firstOrNull;
    final muted = chat?.alertMode == 'off';
    final choice = await _menu([
      (
        LucideIcons.pushPin,
        starred
            ? _tr('Elimină din favorite', 'Remove from favorites')
            : _tr('Adaugă la favorite', 'Add to favorites'),
        'favorite',
      ),
      (LucideIcons.users, t('profile'), 'profile'),
      (LucideIcons.qrCode, t('verifyQr'), 'verify'),
      if (chat != null)
        (LucideIcons.quietMoon, t(muted ? 'chatUnmute' : 'chatMute'), 'mute'),
    ]);
    if (!mounted || !_visible(peer)) return;
    switch (choice) {
      case 'favorite':
        peer.put('favorite', starred ? null : true);
        try {
          if (widget.live) await api.core.persistContact(peer);
        } catch (_) {
          peer.put('favorite', starred ? true : null);
          if (mounted) toast(t('saveFailed'));
        }
      case 'profile':
        widget.openProfile?.call(peer.id);
      case 'verify':
        ui.add = AddRequest(mode: 'verify', id: peer.id);
      case 'mute':
        if (chat == null || !_state.chats.contains(chat)) return;
        final before = chat['alerts'], prior = chat['beforeMute'];
        if (!muted) chat.put('beforeMute', chat.alertMode);
        chat.remove('alertsUntil');
        chat.put('alerts', muted ? chat.remove('beforeMute') : 'off');
        try {
          if (widget.live) await api.core.persistChat(chat);
        } catch (_) {
          chat.put('alerts', before);
          chat.put('beforeMute', prior);
          if (mounted) toast(t('saveFailed'));
        }
    }
  }

  Future<void> _add(int pending) async {
    final action = await _menu([
      (LucideIcons.qrCode, _tr('Cod QR sau link', 'QR code or link'), 'add'),
      (_radarIcon, t('friendNearby'), 'radar'),
      (LucideIcons.users, '${t('requests')} · $pending', 'requests'),
    ]);
    if (!mounted || widget.lock?.locked == true) return;
    switch (action) {
      case 'add':
        ui.add = const AddRequest();
      case 'radar':
        _switch(1);
      case 'requests':
        _switch(3);
    }
  }

  void _back() {
    if (_mode != 0) {
      _switch(0);
    } else {
      setState(() {
        _searching = false;
        _query = '';
      });
    }
  }

  Widget _tool(int mode) => RIconBtn(
    key: ValueKey(mode == 1 ? 'people.radar' : 'people.map'),
    label: t(mode == 1 ? 'friendNearby' : 'chatLive'),
    icon: mode == 1 ? _radarIcon : LucideIcons.foldedMap,
    onTap: () => _switch(mode),
  );

  bool _savingVisibility = false;

  Widget _radarVisibility(RipploState state) {
    final settings = state.settings;
    final visible = !settings.hidden && !settings.nearbyOff;
    final ro = locale.value == 'ro';
    final label = visible
        ? (ro ? 'Ascunde profilul acum' : 'Hide my profile now')
        : (ro ? 'Apari în apropiere 10 minute' : 'Show me nearby for 10 minutes');
    final hint = settings.maximum
        ? t('monitorLocked')
        : settings.nearbyOff ? t('nearbyOffHint') : label;

    Future<void> change(bool on) async {
      if (_savingVisibility || !widget.live || !_current ||
          widget.lock?.locked == true || !identical(state, api.state)) {
        return;
      }
      if (settings.maximum || settings.nearbyOff) {
        toast(t(settings.maximum ? 'monitorLocked' : 'nearbyOff'));
        return;
      }
      _savingVisibility = true;
      try {
        await api.saveSettings({'hidden': !on});
        if (!mounted || !_current || _mode != 1 || widget.lock?.locked == true) return;
        final shown = !state.settings.hidden && !state.settings.nearbyOff;
        toast(shown
            ? (ro ? 'Profil vizibil în apropiere timp de 10 minute'
                  : 'Profile visible nearby for 10 minutes')
            : (ro ? 'Profil ascuns' : 'Profile hidden'));
      } catch (_) {
        if (mounted) toast(t('saveFailed'));
      } finally {
        _savingVisibility = false;
      }
    }

    return Tooltip(
      message: hint,
      child: Semantics(
        toggled: visible,
        child: RIconBtn(
          key: const ValueKey('people.visibility'),
          label: hint,
          onTap: () => change(!visible),
          child: AnimatedContainer(
            duration: motion(context, const Duration(milliseconds: 180)),
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.rc.ok.withValues(alpha: visible ? .16 : 0),
              border: Border.all(
                color: context.rc.ok.withValues(alpha: visible ? .55 : 0),
              ),
            ),
            child: Lucide(
              LucideIcons.users,
              size: 18,
              color: visible ? context.rc.ok : context.rc.text2,
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    if (_mode != 0) {
      return Row(
        children: [
          RIconBtn(
            key: const ValueKey('people.back'),
            icon: LucideIcons.chevronLeft,
            label: t('back'),
            onTap: _back,
          ),
          Expanded(
            child: Text(
              t(
                _mode == 1
                    ? 'friendNearby'
                    : _mode == 2
                    ? 'chatLive'
                    : 'requests',
              ),
              style: rs(context, RipploText.titleLarge),
            ),
          ),
          if (_mode == 1 && widget.live && _current &&
              widget.lock?.locked != true && !_state.settings.hidden &&
              !_state.settings.maximum && !_state.settings.nearbyOff)
            _VisibilityClock(),
          if (_mode == 1) _radarVisibility(_state),
          if (_mode == 1) _tool(2),
          if (_mode == 2) _tool(1),
        ],
      );
    }
    if (_searching) {
      return RHdr(
        children: [
          RIconBtn(
            icon: LucideIcons.chevronLeft,
            label: t('back'),
            onTap: _back,
          ),
          HeaderSearch(
            key: const ValueKey('people.query'),
            onChanged: (v) => setState(() => _query = v),
          ),
        ],
      );
    }
    return RHdr(
      children: [
        RHdrTitle(t('contactsTab'), fit: true),
        Tooltip(
          message: t('search'),
          child: RIconBtn(
            key: const ValueKey('people.search'),
            icon: LucideIcons.search,
            label: t('search'),
            onTap: () => setState(() => _searching = true),
          ),
        ),
        _tool(1),
        _tool(2),
      ],
    );
  }

  Widget _contact(Contact p) {
    final colors = context.rc;
    final route = widget.live && !p.conflict && identical(_state, api.state) &&
        _state.ready && !_state.lockedCall && api.core.mobile.supported &&
        api.core.mobile.selected(p.id) ? api.core.mobile.monitorRoute(p.id) : null;
    final enabled =
        _state.call == null &&
        !p.conflict &&
        (!_state.settings.maximum) &&
        (widget.live ? api.core.canCall(p) : true);
    final ink = enabled
        ? colors.actionText
        : colors.text2.withValues(alpha: .48);
    return GestureDetector(
      key: ValueKey('people.contact.${p.id}'),
      onLongPress: () => _options(p),
      child: RRow(
        compact: true,
        children: [
          Pressable(
            label: t('profile'),
            onTap: () => widget.openProfile?.call(p.id),
            builder: (_, _) => Avatar(name: p.name, photo: p.avatar, size: 46),
          ),
          Expanded(
            child: Pressable(
              onTap: () => widget.openChat?.call(p.id),
              builder: (_, pressed) => Container(
                alignment: Alignment.centerLeft,
                height: 48,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: rs(
                          context,
                          RipploText.rowLabel,
                          pressed ? colors.actionText : colors.text,
                        ),
                      ),
                    ),
                    if (p.identityVerified || p.conflict) ...[
                      const SizedBox(width: 5),
                      Lucide(
                        p.conflict ? LucideIcons.info : LucideIcons.shieldCheck,
                        size: 16,
                        color: p.conflict ? colors.danger : colors.ok,
                        semanticLabel: p.conflict
                            ? _tr('Conflict de identitate', 'Identity conflict')
                            : t('verified'),
                      ),
                    ],
                    if (route != null && route != 'monitorOff') ...[
                      const SizedBox(width: 4),
                      Tooltip(
                        message: 'SimpleX · ${t(route)}',
                        child: Lucide(LucideIcons.radioTower, size: 15,
                            color: route == 'connected' ? colors.ok : colors.text2,
                            semanticLabel: 'SimpleX · ${t(route)}'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RIconBtn(
                label: t('audioCall'),
                icon: LucideIcons.phone,
                size: 20,
                color: ink,
                onTap: enabled ? () => _call(p, false) : null,
              ),
              RIconBtn(
                label: t('videoCall'),
                onTap: enabled ? () => _call(p, true) : null,
                child: CallGlyph(CallSymbol.video, ink, size: 21),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fold(String name) => name
      .toLowerCase()
      .replaceAll(RegExp('[ăâ]'), 'a')
      .replaceAll('î', 'i')
      .replaceAll(RegExp('[șş]'), 's')
      .replaceAll(RegExp('[țţ]'), 't');

  Widget _requests(int count) => RCard(
    children: [
      REntry(
        LucideIcons.users,
        "${t('requests')} · $count",
        opens: true,
        onTap: () => _switch(3),
      ),
    ],
  );

  List<Widget> _directory(List<Contact> all, int pending) {
    final q = _fold(_query.trim());
    final names = {
      for (final p in all)
        if (p.request == null) p.id: _fold(p.name),
    };
    final list = [
      for (final p in all)
        if (p.request == null &&
            (q.isEmpty ||
                names[p.id]!.contains(q) ||
                p.id.toLowerCase().contains(q)))
          p,
    ]..sort((a, b) => names[a.id]!.compareTo(names[b.id]!));
    final favorites = list.where((p) => p['favorite'] == true).toList();
    if (list.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 60, bottom: 12),
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.rc.action.withValues(alpha: .11),
              ),
              child: Lucide(
                q.isEmpty ? LucideIcons.users : LucideIcons.search,
                size: 36,
                color: context.rc.actionText,
              ),
            ),
          ),
        ),
        REmpty(t(q.isEmpty ? 'noContacts' : 'noResults')),
        if (q.isEmpty && pending > 0) _requests(pending),
        if (q.isEmpty)
          Center(
            child: RBtn(
              text: t('addContact'),
              sm: true,
              icon: LucideIcons.plus,
              onTap: () => ui.add = const AddRequest(),
            ),
          ),
      ];
    }
    return [
      if (pending > 0 && q.isEmpty) _requests(pending),
      if (favorites.isNotEmpty && q.isEmpty) ...[
        RSection(_tr('Favorite', 'Favorites')),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final p in favorites)
                Pressable(
                  key: ValueKey('people.favorite.${p.id}'),
                  onTap: () => widget.openChat?.call(p.id),
                  onLongPress: () => _options(p),
                  builder: (_, _) => SizedBox(
                    width: 76,
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: context.rc.actionText,
                              width: 1.5,
                            ),
                          ),
                          child: Avatar(
                            name: p.name,
                            photo: p.avatar,
                            size: 46,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          p.name,
                          style: rs(context, RipploText.rowHint),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
      Row(
        children: [
          Expanded(
            child: RSection(
              '${_tr('Toate contactele', 'All contacts')} · ${list.length}',
            ),
          ),
          if (!_searching)
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: Pressable(
                  key: const ValueKey('people.add'),
                  onTap: () => _add(pending),
                  builder: (_, pressed) => Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 13,
                      horizontal: 4,
                    ),
                    child: Text(
                      t('addContact'),
                      textAlign: TextAlign.end,
                      style: rs(
                        context,
                        RipploText.labelLarge,
                        pressed ? context.rc.text2 : context.rc.actionText,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      for (var i = 0; i < list.length; i++)
        Container(
          decoration: BoxDecoration(
            color: context.rc.surface2,
            borderRadius: BorderRadius.vertical(
              top: i == 0 ? const Radius.circular(22) : Radius.zero,
              bottom: i == list.length - 1
                  ? const Radius.circular(22)
                  : Radius.zero,
            ),
          ),
          child: _contact(list[i]),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale, widget.lock]),
    builder: (context, _) {
      final s = _state;
      final hidden = {
        for (final chat in s.chats)
          if (chat.vaultHidden) chat.id,
      };
      final all = [
        if (_mode == 0 || _mode == 3)
          for (final id in s.contacts.keys)
            if (!hidden.contains(id) && id != s.profile?.ripploId)
              ?s.contact(id),
      ];
      final pending = all.where((p) => p.request != null).toList();
      final neighbors = [
        if (_mode == 1)
          for (final n in s.neighbors)
            if (n['card'] case final card when card is! Map || !hidden.contains(card['id'])) n,
      ];
      final people = [
        if (_mode == 1)
          for (final p in s.people)
            if (!hidden.contains(p.id)) p,
      ];
      final page = RPage(
        key: ValueKey(_mode),
        keepClearOfBars: true,
        fadeEdges: false,
        lazy: _mode == 0,
        fixedViewport: _mode == 2,
        fixedHeader: _header(),
        children: switch (_mode) {
          1 => [
            FindFriendView(
              state: s,
              references: widget.live
                  ? api.core.bluetoothReferences
                  : widget.references,
              live: widget.live,
              lock: widget.lock,
              openChat: widget.openChat,
            ),
            if (neighbors.isNotEmpty) ...[
              _section(context, 'nearby', LucideIcons.waves, neighbors.length),
              RCard(
                children: [
                  for (final n in neighbors) _nearbyRow(context, s, n),
                ],
              ),
            ],
            if (people.isNotEmpty) ...[
              _section(
                context,
                'inMesh',
                LucideIcons.radioTower,
                people.length,
              ),
              RCard(
                children: [for (final p in people) _personRow(context, s, p)],
              ),
            ],
          ],
          2 => [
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
            ),
          ],
          3 => [
            if (pending.isEmpty)
              REmpty(_tr('Nu ai cereri în așteptare', 'No pending requests')),
            for (final peer in pending)
              RCard(
                children: [
                  RRow(
                    children: [
                      Avatar(name: peer.name, photo: peer.avatar, size: 40),
                      Expanded(child: RLabel(peer.name)),
                    ],
                  ),
                  RRow(
                    children: [
                      if (peer.request == 'in')
                        RBtn(
                          sm: true,
                          kind: RBtnKind.ghost,
                          text: t('decline'),
                          onTap: () => api.declineRequest(peer.id),
                        ),
                      _action(
                        context,
                        peer.id,
                        contact: false,
                        add: () => _invite(
                          Person(
                            s.map({
                              'id': peer.id,
                              'name': peer.name,
                              'card': peer.card,
                              'hops': 0,
                            }),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
          ],
          _ => _directory(all, pending.length),
        },
      );
      return PopScope(
        canPop: _mode == 0 && !_searching,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !ui.hasSheet && (_mode != 0 || _searching)) _back();
        },
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            physics: _mode == 2
                ? const ClampingScrollPhysics()
                : const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
          ),
          child: _mode == 2
              ? page
              : RefreshIndicator(
                  onRefresh: () async {
                    if (widget.live && !s.peopleRefreshing) {
                      await api.refreshPeople();
                    }
                  },
                  child: page,
                ),
        ),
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
        Expanded(child: RLabel(name)),
        action,
      ],
    );
  }

  Widget _personRow(BuildContext context, RipploState s, Person p) => RRow(
    children: [
      Avatar(name: p.name, photo: s.contact(p.id)?.avatar, size: 40),
      Expanded(child: RLabel(p.name)),
      _action(
        context,
        p.id,
        contact: p.isContact || _isContact(p.id),
        add: () => _invite(p),
      ),
    ],
  );
}

class _VisibilityClock extends StatefulWidget {
  @override
  State<_VisibilityClock> createState() => _VisibilityClockState();
}

class _VisibilityClockState extends State<_VisibilityClock> {
  late final AppLifecycleListener _lifecycle;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _refreshClock);
    _schedule();
  }

  void _schedule() {
    _tick?.cancel();
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        api.core.visibilitySecondsLeft > 0) {
      _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (api.core.visibilitySecondsLeft == 0) timer.cancel();
        if (mounted) setState(() {});
      });
    }
  }

  void _refreshClock(AppLifecycleState state) {
    _schedule();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = api.core.visibilitySecondsLeft;
    if (left <= 0) return const SizedBox.shrink();
    return Text('${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}',
        style: TextStyle(fontSize: 12, color: context.rc.ok));
  }
}
