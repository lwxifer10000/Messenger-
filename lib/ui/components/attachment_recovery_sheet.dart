import 'package:material_ui/material_ui.dart';

import '../../core/messenger_core.dart' show Core;
import '../../data/app_database.dart';
import '../../data/backup_metadata.dart' show backupErrorKey, groupCode;
import '../../mesh/native_mesh_bridge.dart' show MeshBridge, MeshError;
import '../../translations.dart';
import '../../util/byte_encoding.dart' show unb64;
import '../shared_widgets.dart';
import 'chat_document.dart' show fileSizeLabel;
import 'recovery_window.dart';

/// Independent of the gallery view: launching Android's document picker
/// clears the gallery. Only the opaque request survives that transition.
class AttachmentRecoverySheet extends StatefulWidget {
  const AttachmentRecoverySheet(this.core, this.file, this.platform, {super.key});
  final Core core;
  final LocalAttachment file;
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
  AttachmentRecovery? _plan;
  String? _error;
  int? _targetTime;
  bool _active = true, _protected = false, _busy = false;

  bool get _eligible {
    if (!mounted || !_active) return false;
    final core = widget.core, file = widget.file;
    final state = core.state;
    if (!state.ready || state.lockedCall || state.devCrypto || state.insecureStorage ||
        _account.isEmpty || state.profile?.ripploId != _account ||
        !identical(core.dbOrNull, _db) || !identical(core.mesh, widget.platform)) {
      return false;
    }
    final chat = core.chatOf(file.peer);
    return chat != null && !chat.vaultHidden && !chat.excluded &&
        chat.change(file.id)?['op'] != 'hide' && !core.unsent.contains(file.id) &&
        !_db.deleting.contains(file.id) && core.localCopyIdle(file.id, file.blob);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      if (!_active) {
        _input.clear();
        _plan?.discard();
        _plan = null;
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _plan?.discard();
    _input.dispose();
    _window.release();
    super.dispose();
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
      final match = await _db.recoveryRequest(widget.file, current: () => _eligible);
      if (match == null || !_eligible) {
        _error = 'backupAbsent229';
        return;
      }
      final report = await widget.platform.inspectArchive(code,
          attachment: {...match, 'identity': _account});
      final encoded = report['sealedBlob'];
      if (!_eligible || encoded is! String || encoded.length > 28000000) {
        _error = 'backupAbsent229';
        return;
      }
      final sealed = unb64(encoded);
      try {
        final plan = await _db.reviewRecovery(widget.file, match, sealed, current: () => _eligible);
        if (!_eligible || plan == null) {
          plan?.discard();
          _error = 'backupAbsent229';
          return;
        }
        _targetTime = match['ts'] as int?;
        _plan = plan;
      } finally {
        sealed.fillRange(0, sealed.length, 0);
      }
    } on MeshError catch (e) {
      if (e.code != 'cancelled') _error = backupErrorKey(e.code);
    } catch (_) {
      _error = 'backupAbsent229';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final plan = _plan;
    if (_busy || plan == null || !_eligible) return;
    setState(() => _busy = true);
    try {
      final added = await _db.restoreMissing(plan, current: () => _eligible);
      if (added && mounted && identical(widget.core.dbOrNull, _db)) {
        final file = widget.file;
        final msg = widget.core.state.msgs(file.peer)?.where((m) => m.id == file.id).firstOrNull;
        if (msg != null && msg.att?.attId == file.blob) {
          msg.remove('attachmentMissing');
          msg.remove('duplicateRemoved');
        }
        if (_eligible) Navigator.pop(context, true);
      } else {
        _error = 'backupAbsent229';
      }
    } catch (_) {
      _error = 'bk_failed';
    } finally {
      plan.discard();
      _plan = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.core.state,
    builder: (context, _) => SettingsStyle(child: RSheet(
      onDismiss: () => Navigator.pop(context),
      children: [
        RSheetTitle(t('backupOne229')),
        if (_protected && _eligible) ...[
          RSheetText(t('backupOneHint229')),
          if (_plan == null) ...[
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
            RSheetText([
              widget.core.chatOf(widget.file.peer)!.name,
              if (_targetTime case final ts? when ts > 0 && ts < 8640000000000000)
                DateTime.fromMillisecondsSinceEpoch(ts).toString().split('.').first,
            ].join(' · ')),
            RSheetText(t('backupFound229', {'size': fileSizeLabel(widget.file.size)})),
            RBtn(text: t('backupOne229'), onTap: _busy ? null : _add),
          ],
        ] else if (_protected && _active)
          RSheetText(t('backupAbsent229')),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final key? when _active) RSheetText(t(key)),
        RBtn(text: t('cancel'), kind: RBtnKind.ghost,
            onTap: () => Navigator.pop(context)),
      ],
    )),
  );
}
