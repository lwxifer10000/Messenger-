import 'package:material_ui/material_ui.dart';

import '../../core/messenger_core.dart';
import '../../translations.dart';
import '../../util/js_compat.dart' as js;
import '../shared_widgets.dart';

/// The native event is only an invalidation. The same pinned session check
/// used in the contact profile decides whether the key may be displayed.
class SessionKeyBadge extends StatefulWidget {
  const SessionKeyBadge({super.key, required this.core, required this.peer});

  final Core core;
  final String peer;

  /// Use the same eligibility and identity boundary in the list and the chat.
  /// The name can shrink first, preserving space for a confirmed key.
  static Widget beside(Widget name, {required String id, required Core? core}) {
    if (core == null || core.state.devCrypto || core.state.lockedCall) {
      return name;
    }
    final peer = core.contactOf(id);
    if (peer == null ||
        peer.ik == null ||
        peer.conflict ||
        js.truthy(peer.request)) {
      return name;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: name),
        SessionKeyBadge(key: ValueKey((id, peer.ik)), core: core, peer: id),
      ],
    );
  }

  @override
  State<SessionKeyBadge> createState() => _SessionKeyBadgeState();
}

class _SessionKeyBadgeState extends State<SessionKeyBadge> {
  late final AppLifecycleListener _lifecycle;
  late VoidCallback _unsubscribe;
  int _revision = 0;
  bool _active = false;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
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
    _listen();
  }

  @override
  void didUpdateWidget(SessionKeyBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.core != oldWidget.core || widget.peer != oldWidget.peer) {
      _unsubscribe();
      _listen();
    }
  }

  void _listen() {
    final core = widget.core;
    _unsubscribe = core.mesh.on('signalSessionChanged', (event) {
      if (!mounted || core != widget.core) return;
      final tag = event['tag'];
      if (tag == null || tag == core.nodeOf(widget.peer)) _refresh();
    });
    _refresh();
  }

  Future<void> _refresh() async {
    final revision = ++_revision;
    if (_active) setState(() => _active = false);
    if (_hidden) return;
    try {
      final confirmed = await widget.core.singleUsed(widget.peer);
      if (mounted && revision == _revision && confirmed) {
        setState(() => _active = true);
      }
    } catch (_) {
      // A locked, missing or unreadable session cannot show a positive badge.
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return const SizedBox.shrink();
    final green = context.rc.ok;
    return Tooltip(
      message: "${t('pqActive')}\n${t('pqSingle')}",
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
    );
  }
}
