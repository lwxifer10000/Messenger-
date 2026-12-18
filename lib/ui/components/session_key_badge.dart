import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart' show Chat, Contact;
import '../../core/messenger_core.dart';
import '../../crypto/contact_card_codec.dart' show deriveIds;
import '../../translations.dart';
import '../../util/byte_encoding.dart' show hex, unb64;
import '../../util/js_compat.dart' as js;
import '../shared_widgets.dart';

// Pin the contact object as well as a snapshot of its mutable identity key.
typedef _Member = ({String id, String ik, Contact contact});

/// A group has one local Signal session per other member, never a shared
/// session. The stored roster excludes this device's own user.
class SessionKeyBadge extends StatefulWidget {
  const SessionKeyBadge._({
    required super.key,
    required this.core,
    required this.group,
    required List<_Member> members,
  }) : _members = members;

  final Core core;
  final bool group;
  final List<_Member> _members;

  static Widget beside(
    Widget name, {
    required String id,
    required Chat? chat,
    required Core? core,
  }) {
    if (core == null || core.state.devCrypto || core.state.lockedCall) {
      return name;
    }
    final group = chat?.type == 'group';
    if (!group && chat != null && chat.type != 'direct') return name;
    final self = core.state.profile?.ripploId;
    if (group && (self == null || self.isEmpty)) return name;
    // Never filter an incomplete roster down to its known contacts.
    final ids = group ? chat!['members'] : [id];
    if (ids is! List || ids.isEmpty || ids.length >= maxGroup) return name;
    final members = <_Member>[];
    final seen = <String>{};
    for (final other in ids) {
      if (other is! String ||
          other.isEmpty ||
          other == self ||
          !seen.add(other)) {
        return name;
      }
      final peer = core.contactOf(other);
      final ik = peer?.ik;
      if (peer == null ||
          ik == null ||
          peer.conflict ||
          js.truthy(peer.request)) {
        return name;
      }
      members.add((id: other, ik: ik, contact: peer));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: name),
        SessionKeyBadge._(
          key: ValueKey(('session', id)),
          core: core,
          group: group,
          members: members,
        ),
      ],
    );
  }

  @override
  State<SessionKeyBadge> createState() => _SessionKeyBadgeState();
}

/// Share one native check across mounted rows for the same identity. There is
/// no persistent cache. The last row to leave disposes the subscription.
class _SessionCheck extends ValueNotifier<int> {
  static final _live = Expando<Map<_Member, _SessionCheck>>();

  static _SessionCheck watch(Core core, _Member peer, VoidCallback changed) {
    final sessions = _live[core] ??= {};
    final check = sessions.putIfAbsent(peer, () => _SessionCheck(core, peer));
    check.addListener(changed);
    return check;
  }

  final Core core;
  final _Member peer;
  AppLifecycleListener? _lifecycle;
  VoidCallback? _unsubscribe;
  int _revision = 0;
  bool _hidden = false;

  _SessionCheck(this.core, this.peer) : super(0) {
    final String tag;
    try {
      final key = unb64(peer.ik);
      if (key.length != 33) return;
      final identity = deriveIds(key);
      if (identity.ripploId != peer.id) return;
      tag = hex(identity.tag);
    } on FormatException {
      return;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    _hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _hidden = true;
        _refresh();
      },
      onResume: () {
        _hidden = false;
        _refresh();
      },
    );
    _unsubscribe = core.mesh.on('signalSessionChanged', (event) {
      if (event['tag'] == null || event['tag'] == tag) _refresh();
    });
    _refresh();
  }

  Future<void> _refresh() async {
    final revision = ++_revision;
    value = 0;
    if (_hidden) return;
    try {
      final confirmed = await core.liveEvidence(peer.id);
      if (revision == _revision &&
          confirmed != 0 &&
          identical(core.contactOf(peer.id), peer.contact) &&
          peer.contact.ik == peer.ik) {
        value = confirmed;
      }
    } catch (_) {
      // A locked, missing or unreadable session cannot show a positive badge.
    }
  }

  void unwatch(VoidCallback changed) {
    removeListener(changed);
    if (hasListeners) return;
    _live[core]!.remove(peer);
    _revision++;
    _unsubscribe?.call();
    _lifecycle?.dispose();
    dispose();
  }
}

class _SessionKeyBadgeState extends State<SessionKeyBadge> {
  late List<_SessionCheck> _checks;

  void _changed() => setState(() {});

  void _listen() {
    _checks = [
      for (final peer in widget._members)
        _SessionCheck.watch(widget.core, peer, _changed),
    ];
  }

  void _stop() {
    for (final check in _checks) {
      check.unwatch(_changed);
    }
  }

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SessionKeyBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.core != oldWidget.core ||
        !listEquals(widget._members, oldWidget._members)) {
      _stop();
      _listen();
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_checks.isEmpty) return const SizedBox.shrink();
    final green = context.rc.ok;
    final single = _checks.every((c) => (c.value & 16) != 0);
    final live = _checks.any((c) => (c.value & 32) != 0);
    final both = _checks.every((c) => (c.value & 47) == 35);
    final missing = _checks.any((c) => (c.value & 12) != 0);
    final hint = missing
        ? 'trMissing'
        : !both
        ? 'trWaiting'
        : widget.group
        ? 'trGroup'
        : 'trBoth';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (live)
          Tooltip(
            message: 'Triple Ratchet\n${t(hint)}',
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 5),
              child: Lucide(
                missing
                    ? LucideIcons.shieldAlert
                    : both
                    ? LucideIcons.shieldCheck
                    : LucideIcons.shieldQuestion,
                color: missing
                    ? context.rc.warn
                    : both
                    ? green
                    : context.rc.text2,
                size: 20,
              ),
            ),
          ),
        if (single)
          Tooltip(
            message:
                "${t('pqActive')}\n${t(widget.group ? 'pqGroup' : 'pqSingle')}",
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(color: green, shape: BoxShape.circle),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Lucide(
                    LucideIcons.keyRound,
                    color: onAccentFor(green),
                    size: 14,
                    strokeWidth: 2.4,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
