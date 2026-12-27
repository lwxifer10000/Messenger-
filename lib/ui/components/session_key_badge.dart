import '../../routing/route_diagnostic.dart';
import '../../services/private_clipboard.dart';
import '../ui_request_state.dart' show toast;
import '../../routing/delivery_speed.dart';
import 'relay_consent.dart';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart' show Chat, Contact, SecurityProfile;
import '../../core/messenger_core.dart';
import '../../crypto/contact_card_codec.dart' show deriveIds;
import '../../translations.dart';
import '../../util/byte_encoding.dart' show hex, unb64;
import '../../util/js_compat.dart' as js;
import '../shared_widgets.dart';

part 'security_monitor.dart';

// Pin the contact object as well as a snapshot of its mutable identity key.
typedef _Member = ({String id, String ik, Contact contact, String roster});

/// A group has one local Signal session per other member, never a shared
/// session. The stored roster excludes this device's own user.
class SessionKeyBadge extends StatefulWidget {
  const SessionKeyBadge._({
    required super.key,
    required this.core,
    required this.contact,
    required Widget Function(_SecurityCapsule, List<int>) render,
    required List<_Member> members,
  }) : _render = render,
       _members = members;

  final Widget Function(_SecurityCapsule, List<int>) _render;
  final Core core;
  final Contact? contact;
  final List<_Member> _members;

  static Widget beside(
    Widget name, {
    required String id,
    required Chat? chat,
    required Contact? contact,
    required Core? core,
    VoidCallback? open,
    VoidCallback? close,
    VoidCallback? profile,
  }) {
    final group = chat?.type == 'group';
    if (!group &&
        (contact == null ||
            js.truthy(contact.request) ||
            (chat != null && chat.type != 'direct'))) {
      return name;
    }
    if (core != null && (core.state.devCrypto || core.state.lockedCall)) {
      return name;
    }
    final peer = group ? null : contact;
    final members = core == null || peer?.conflict == true
        ? null
        : _participants(core, id, chat);
    // Never use a partial roster or a previous session after an identity change.
    Widget render(_SecurityCapsule evidence, List<int> flags) {
      if (core == null || (open == null && close == null)) return evidence;
      return _Monitor(
        core: core,
        id: id,
        chat: chat,
        evidence: evidence,
        flags: flags,
        open: open,
        close: close,
        profile: profile,
      );
    }

    final indicator = members == null || core == null
        ? render(_SecurityCapsule(contact: peer), const [])
        : SessionKeyBadge._(
            key: ValueKey(('session', id, close != null)),
            render: render,
            core: core,
            contact: peer,
            members: members,
          );
    if (close != null) return indicator;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Give a long or enlarged name its own line on very narrow screens.
        final room =
            constraints.maxWidth -
            (open != null && core != null ? 84 : _SecurityCapsule.width(group));
        if (room < 8 + MediaQuery.textScalerOf(context).scale(40)) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              name,
              const SizedBox(height: 2),
              FittedBox(fit: BoxFit.scaleDown, child: indicator),
            ],
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: name),
            const SizedBox(width: 8),
            indicator,
          ],
        );
      },
    );
  }

  static List<_Member>? _participants(Core core, String id, Chat? chat) {
    final group = chat?.type == 'group';
    final self = core.state.profile?.ripploId;
    if (group && (self == null || self.isEmpty)) return null;
    // Never filter an incomplete roster down to its known contacts.
    final ids = group ? chat!['members'] : [id];
    if (ids is! List || ids.isEmpty || ids.length >= maxGroup) return null;
    final members = <_Member>[];
    // Two mounted views may overlap while the roster changes. Never share
    // pending checks across different sets of recipients.
    final roster = ids.whereType<String>().join('\u0000');
    final seen = <String>{};
    for (final other in ids) {
      if (other is! String ||
          other.isEmpty ||
          other == self ||
          !seen.add(other)) {
        return null;
      }
      final peer = core.contactOf(other);
      final ik = peer?.ik;
      if (peer == null ||
          ik == null ||
          peer.conflict ||
          js.truthy(peer.request)) {
        return null;
      }
      members.add((id: other, ik: ik, contact: peer, roster: roster));
    }
    return members;
  }

  @override
  State<SessionKeyBadge> createState() => _SessionKeyBadgeState();
}

/// The chat header and group sheet share live checks until both unmount.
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
    return widget._render(
      _SecurityCapsule(
        contact: widget.contact,
        single: _checks.isNotEmpty && _checks.every((c) => (c.value & 16) != 0),
        both: _checks.isNotEmpty && _checks.every((c) => (c.value & 47) == 35),
        missing: _checks.any((c) => (c.value & 12) != 0),
      ),
      [for (final c in _checks) c.value],
    );
  }
}

class _SecurityCapsule extends StatelessWidget {
  const _SecurityCapsule({
    required this.contact,
    this.single = false,
    this.both = false,
    this.missing = false,
  });

  // Only a one-to-one chat has a single identity to verify.
  final Contact? contact;
  final bool single, both, missing;

  static const _size = 17.0, _padding = 8.0, _gap = 5.5, _divider = .7;
  static double width(bool group) {
    final count = group ? 2 : 3;
    return 2 * _padding + count * _size + (count - 1) * (2 * _gap + _divider);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final muted = dark ? const Color(0xffa3abb6) : const Color(0xff727985);
    final peer = contact;
    final group = peer == null;
    final conflict = peer?.conflict == true;
    final unverified = peer != null && !peer.identityVerified;
    final frame = conflict
        ? c.danger
        : missing || unverified
        ? c.warn
        : both && single
        ? c.ok
        : muted;
    final hint = missing
        ? 'trMissing'
        : !both
        ? 'trWaiting'
        : group
        ? 'trGroup'
        : 'trBoth';
    final symbols = <(LucideData, Color, String)>[
      if (peer != null)
        if (conflict)
          (LucideIcons.circleAlert, c.danger, t('conflictWarning'))
        else if (unverified)
          (LucideIcons.circleQuestion, c.warn, t('unverifiedWarning'))
        else
          (
            LucideIcons.check,
            c.ok,
            "${t('identityConfirmed')}\n${t('method_${peer.verification}')}",
          ),
      (
        missing
            ? LucideIcons.shieldAlert
            : both
            ? LucideIcons.shieldCheck
            : LucideIcons.shieldQuestion,
        missing
            ? c.warn
            : both
            ? c.ok
            : muted,
        'Triple Ratchet\n${t(hint)}',
      ),
      (
        LucideIcons.keyRound,
        single ? c.ok : muted,
        single
            ? "${t('pqActive')}\n${t(group ? 'pqGroup' : 'pqSingle')}"
            : t(group ? 'pqGroupPending' : 'pqSinglePending'),
      ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            frame.withValues(alpha: dark ? .13 : .10),
            frame.withValues(alpha: dark ? .065 : .045),
          ],
        ),
        border: Border.all(
          color: frame.withValues(
            alpha: frame == c.ok ? (dark ? .36 : .29) : (dark ? .39 : .35),
          ),
          width: .75,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _padding, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, (icon, color, label)) in symbols.indexed) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _gap),
                  child: Container(
                    height: 11,
                    width: _divider,
                    color: frame.withValues(alpha: .28),
                  ),
                ),
              Tooltip(
                message: label,
                child: Lucide(
                  icon,
                  color: color,
                  size: _size,
                  strokeWidth: icon == LucideIcons.check ? 2.45 : 2.1,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
