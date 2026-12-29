import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/messenger_core.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

/// Mounted only in the unlocked foreground shell. Incoming call overlays
/// paint above the navigator, so the prompt must sit above both overlays.
class DirectCallConsent extends StatefulWidget {
  const DirectCallConsent({super.key, required this.core, required this.rtc});
  final Core core;
  final SimplexCalls rtc;

  @override
  State<DirectCallConsent> createState() => _DirectCallConsentState();
}

class _DirectCallConsentState extends State<DirectCallConsent> {
  late final AppLifecycleListener _lifecycle;
  Completer<bool>? _pending;
  Timer? _timeout;
  String _names = '';

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _finish(false);
      },
    );
    widget.rtc.approveDirectCall = _ask;
  }

  bool get _eligible =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      widget.core.rtc == widget.rtc &&
      !widget.core.state.lockedCall &&
      widget.core.state.ready &&
      !widget.core.profileIncomplete;

  Future<bool> _ask(List<String> peers) async {
    if (!_eligible || _pending != null || peers.isEmpty) return false;
    final core = widget.core;
    final profile = core.state.settings.profile;
    final contacts = {for (final p in peers) p: core.contactOf(p)};
    if (contacts.values.any((c) => c == null)) return false;
    bool valid() =>
        _eligible &&
        profile == core.state.settings.profile &&
        contacts.entries.every(
          (e) => identical(core.contactOf(e.key), e.value),
        );
    if (await core.mesh.isLocked() || !valid() || _pending != null) {
      return false;
    }
    // Starting or answering a verified individual call is an explicit tap.
    // Keep the prompt for Maximum Privacy and group calls.
    final call = core.state.call;
    if (!core.state.settings.maximum && !core.state.settings.relayOnly &&
        peers.length == 1 &&
        contacts[peers.single]?.identityVerified == true &&
        call != null && (call.dir == 'out' || call.dir == 'in') &&
        call.status == 'ringing' &&
        call.peer == peers.single && call.id != null) {
      return true;
    }
    final pending = Completer<bool>();
    setState(() {
      _names = contacts.entries.map((e) => e.value?.name ?? e.key).join(', ');
      _pending = pending;
    });
    _timeout = Timer(const Duration(seconds: 25), () => _finish(false));
    if (!await pending.future || !valid()) return false;
    return !await core.mesh.isLocked() && valid();
  }

  void _finish(bool result) {
    final pending = _pending;
    if (pending == null) return;
    _timeout?.cancel();
    setState(() => _pending = null);
    pending.complete(result);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timeout?.cancel();
    _pending?.complete(false);
    if (widget.rtc.approveDirectCall == _ask) {
      widget.rtc.approveDirectCall = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _pending == null
      ? const SizedBox.shrink()
      : BlockSemantics(
          child: RSheet(
            onDismiss: () => _finish(false),
            label: t('directCallTitle'),
            children: [
              RSheetTitle(t('directCallTitle')),
              RSheetText(_names),
              RSheetText(t('directCallWarning')),
              if (widget.core.state.settings.maximum)
                RSheetText(t('directCallTor')),
              RBtn(
                block: true,
                text: t('directCallAllow'),
                onTap: () => _finish(true),
              ),
              RBtn(
                block: true,
                text: t('cancel'),
                kind: RBtnKind.ghost,
                onTap: () => _finish(false),
              ),
            ],
          ),
        );
}
