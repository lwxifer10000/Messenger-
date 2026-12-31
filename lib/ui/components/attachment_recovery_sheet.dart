import 'package:material_ui/material_ui.dart';

import '../../core/messenger_core.dart' show Core;
import '../../data/app_database.dart';
import '../../data/backup_metadata.dart' show backupErrorKey, groupCode;
import '../../mesh/native_mesh_bridge.dart' show MeshBridge, MeshError;
import '../../translations.dart';
import '../shared_widgets.dart';
import 'chat_document.dart' show fileSizeLabel;
import 'recovery_window.dart';

/// Independent of the gallery view: launching Android's document picker
/// clears the gallery. Only the opaque request survives that transition.
class AttachmentRecoverySheet extends StatefulWidget {
  const AttachmentRecoverySheet(this.core, this.files, this.platform, {super.key});
  final Core core;
  final List<LocalAttachment> files;
  final MeshBridge platform;

  @override
  State<AttachmentRecoverySheet> createState() => _AttachmentRecoverySheetState();
}

class _AttachmentRecoverySheetState extends State<AttachmentRecoverySheet>
    with WidgetsBindingObserver {
  final _window = RecoveryWindow();
  final _input = TextEditingController();
  late final Db _db = widget.core.db;
  late final String _account = widget.core.state.profile?.ripploId ?? '';
  List<AttachmentRecovery> _plans = const [];
  String? _error;
  bool _active = true, _protected = false, _busy = false, _committing = false;
  bool get _multiple => widget.files.length > 1;

  bool get _eligible {
    if (!mounted || !_active) return false;
    final core = widget.core;
    final state = core.state;
    if (!state.ready || state.lockedCall || state.devCrypto || state.insecureStorage ||
        _account.isEmpty || state.profile?.ripploId != _account ||
        !identical(core.dbOrNull, _db) || !identical(core.mesh, widget.platform)) {
      return false;
    }
    return widget.files.every((file) {
      final chat = core.chatOf(file.peer);
      return chat != null && !chat.vaultHidden && !chat.excluded &&
          chat.change(file.id)?['op'] != 'hide' && !core.unsent.contains(file.id) &&
          !_db.deleting.contains(file.id) && core.localCopyIdle(file.id, file.blob);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.core.state.addListener(_checkVisibility);
    _protect();
  }

  Future<void> _protect() async {
    try {
      await _window.protect(widget.platform);
      if (mounted) setState(() => _protected = true);
    } catch (_) {
      if (mounted) setState(() => _error = 'bk_window_protection');
    }
  }

  void _discard() {
    _input.clear();
    for (final plan in _plans) {
      plan.discard();
    }
    _plans = const [];
  }

  void _checkVisibility() {
    if (!_eligible) _discard();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      if (!_active) _discard();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.core.state.removeListener(_checkVisibility);
    _discard();
    _input.dispose();
    _window.release();
    super.dispose();
  }

  void _cancel() {
    if (_committing) return;
    _active = false;
    _discard();
    Navigator.pop(context);
  }

  Future<void> _check() async {
    if (_busy || !_protected || !_eligible) return;
    final code = _input.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 30) return;
    _input.clear();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final plans = await _db.reviewSelection(widget.files,
          current: () => _eligible,
          inspect: (request) => widget.platform.inspectArchive(code,
              attachment: {...request, 'identity': _account}));
      if (!_eligible || plans.isEmpty) {
        for (final plan in plans) {
          plan.discard();
        }
        _error = 'backupAbsent229';
        return;
      }
      _plans = plans;
    } on MeshError catch (e) {
      if (e.code != 'cancelled') _error = backupErrorKey(e.code);
    } catch (_) {
      _error = 'backupAbsent229';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final plans = _plans;
    if (_busy || plans.isEmpty || !_eligible) return;
    setState(() => _committing = _busy = true);
    try {
      final added = await _db.restoreSelection(plans, current: () => _eligible);
      if (added && mounted && identical(widget.core.dbOrNull, _db)) {
        for (final plan in plans) {
          final file = plan.file;
          final msg = widget.core.state.msgs(file.peer)?.where((m) => m.id == file.id).firstOrNull;
          if (msg != null && msg.att?.attId == file.blob) {
            msg.remove('attachmentMissing');
            msg.remove('duplicateRemoved');
          }
        }
        if (_eligible) Navigator.pop(context, plans.length);
      } else {
        _error = 'backupChanged231';
      }
    } catch (_) {
      _error = 'bk_failed';
    } finally {
      if (mounted) {
        _discard();
        setState(() => _committing = _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.core.state,
    builder: (context, _) => PopScope(
      canPop: !_committing,
      child: SettingsStyle(child: RSheet(
        onDismiss: _cancel,
        children: [
          RSheetTitle(t(_multiple ? 'backupMany231' : 'backupOne229')),
          if (_protected && _eligible) ...[
            RSheetText(t(_multiple ? 'backupManyHint231' : 'backupOneHint229')),
            if (_plans.isEmpty) ...[
              RField(controller: _input, obscure: true, privateInput: true,
                  enabled: !_busy, keyboardType: TextInputType.number,
                  label: t('recoveryCode'),
                  onChanged: (value) {
                    final grouped = groupCode(value);
                    if (grouped != value) {
                      _input.value = TextEditingValue(text: grouped,
                          selection: TextSelection.collapsed(offset: grouped.length));
                    }
                    setState(() => _error = null);
                  }),
              RBtn(text: t('backupFind229'),
                  onTap: _busy || _input.text.replaceAll(RegExp(r'\D'), '').length != 30
                      ? null : _check),
            ] else ...[
              for (final plan in _plans)
                RSheetText([
                  if (plan.name.isNotEmpty) plan.name,
                  widget.core.chatOf(plan.file.peer)!.name,
                  if (plan.ts > 0 && plan.ts < 8640000000000000)
                    DateTime.fromMillisecondsSinceEpoch(plan.ts).toString().split('.').first,
                  if (_multiple) fileSizeLabel(plan.file.size),
                ].join(' · ')),
              if (_multiple)
                RSheetText(t('backupFound231', {
                  'found': _plans.length, 'total': widget.files.length,
                  'size': fileSizeLabel(_plans.fold<int>(0, (n, plan) => n + plan.file.size)),
                }))
              else
                RSheetText(t('backupFound229', {'size': fileSizeLabel(widget.files.single.size)})),
              RBtn(text: t(_multiple ? 'backupConfirm231' : 'backupOne229'),
                  onTap: _busy ? null : _add),
            ],
          ] else if (_protected && _active)
            RSheetText(t('backupAbsent229')),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final key? when _active) RSheetText(t(key)),
          RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: _committing ? null : _cancel),
        ],
      )),
    ),
  );
}
