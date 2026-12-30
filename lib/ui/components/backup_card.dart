import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../data/backup_metadata.dart'
    show groupCode, saveBackup, backupErrorKey;
import '../../translations.dart';
import '../../mesh/native_mesh_bridge.dart' as bridge;
import '../ui_request_state.dart';
import 'recovery_window.dart';
import '../shared_widgets.dart';
import 'fractional_text_and_section_head.dart';

String localeDateTime(int ms, [String? loc]) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(d.minute)}:${two(d.second)}';
  if ((loc ?? locale.value) == 'ro') {
    return '${two(d.day)}.${two(d.month)}.${d.year}, ${two(d.hour)}:$clock';
  }
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${d.month}/${d.day}/${d.year}, $h:$clock ${d.hour < 12 ? 'AM' : 'PM'}';
}

class BackupCard extends StatefulWidget implements Margined {
  const BackupCard({
    super.key,
    this.mesh,
    this.backupMeta,
    this.onRestored,
    this.showTitle = true,
  });
  final bool showTitle;

  final Future<void> Function(String?)? onRestored;
  final bridge.Mesh? mesh;
  final Map<String, Object?> Function()? backupMeta;

  @override
  double get marginTop => 16;

  @override
  double get marginBottom => kCardMarginBottom;

  @override
  State<BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<BackupCard> with WidgetsBindingObserver {
  Map<String, Object?> _inspection = const {};
  bool _saving = false;
  bool _hidden = false;
  final _window = RecoveryWindow();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _hidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (!_hidden) return;
    if (_step == 'code' || _step == 'check' || _step == 'inspection') _close();
    if (_step == 'restore' || _step == 'verifyArchive') {
      setState(() => _restoreCode.clear());
    }
  }

  Map<String, Object?> _status = const {
    'enabled': false,
    'lastAt': 0,
    'folder': null,
  };
  String? _step;
  String _code = '';
  bool _setup = false;
  String _check = '';
  bool _busy = false;
  String? _progress;
  String? _failure;
  String? _activationError;
  bool _activating = false;
  int _statusRequest = 0;
  bridge.Unsub? _unlisten;
  final _input = TextEditingController();
  final _restoreCode = TextEditingController();
  final _saveUser = TextEditingController(text: 'Messenger');
  final _saveCode = TextEditingController();
  final _saveNode = FocusNode();
  final _userNode = FocusNode();
  String _restoreError = '';

  bridge.Mesh get _mesh => widget.mesh ?? bridge.mesh;

  List<String> get _groups => [
    for (final m in RegExp(r'.{1,5}').allMatches(_code)) m.group(0)!,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_mesh.isNative) _refresh();
    if (_mesh is bridge.MeshBridge) {
      _unlisten = _mesh.on('backupProgress', (data) {
        if (!mounted) return;
        final phase = data['phase'];
        if (phase == 'done') {
          setState(() => _progress = null);
          _refresh();
        } else if (phase == 'writing' || phase == 'checking') {
          setState(() => _progress = 'bk_$phase');
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unlisten?.call();
    _window.release();
    _input.dispose();
    _restoreCode.dispose();
    _saveUser.dispose();
    _saveCode.dispose();
    _saveNode.dispose();
    _userNode.dispose();
    _saveTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final request = ++_statusRequest;
    try {
      final s = await _mesh.backupStatus().timeout(const Duration(seconds: 10));
      if (mounted && request == _statusRequest) {
        setState(() {
          _status = s;
          _failure = s['lastError'] is String
              ? backupErrorKey(s['lastError'] as String)
              : null;
        });
      }
    } catch (e) {
      if (!mounted || request != _statusRequest) return;
      setState(() {
        _failure = e is TimeoutException
            ? 'backupStatusTimeout'
            : backupErrorKey(e is bridge.MeshError ? e.code : null);
      });
    }
  }

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await fn();
    } catch (e) {
      final code = e is bridge.MeshError ? e.code : null;
      if (code != 'cancelled') {
        if (mounted) toast(t(backupErrorKey(code)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _close() => setState(() {
    _window.release();
    _stopSaving();
    _step = null;
    _inspection = const {};
    _code = '';
    _check = '';
    _input.clear();
    _restoreCode.clear();
    _restoreError = '';
  });

  bool get _restoreOk =>
      _restoreCode.text.replaceAll(RegExp(r'\D'), '').length == 30 && !_busy;

  Future<void> _openArchive(String step) => _run(() async {
    final privacy = _mesh as bridge.RecoveryPrivacy;
    try {
      await _window.protect(privacy);
      if (!mounted || _hidden) return;
      setState(() => _step = step);
    } finally {
      if (_step != step) _window.release();
    }
  });

  void _askRestore() => ui.confirm = ConfirmRequest(
    title: t('restoreFromBackup'),
    text: t('restoreOverwrite'),
    ok: t('continue'),
    danger: true,
    onOk: () => _openArchive('restore'),
  );

  void _onRestoreCode(String v) {
    final g = groupCode(v);
    if (g != v) {
      _restoreCode.value = TextEditingValue(
        text: g,
        selection: TextSelection.collapsed(offset: g.length),
      );
    }
    setState(() => _restoreError = '');
  }

  Future<void> _verifyArchive() async {
    final platform = _mesh;
    if (!_restoreOk || platform is! bridge.MeshBridge) return;
    await _run(() async {
      final report = await platform.inspectArchive(
          _restoreCode.text.replaceAll(RegExp(r'\D'), ''));
      if (!mounted || _step != 'verifyArchive') return;
      _restoreCode.clear();
      if (report['verified'] == true && !_hidden) {
        const counters = ['chats', 'messages', 'attachments', 'missing', 'external', 'removed', 'orphaned'];
        if (!counters.every((key) => report[key] is int && (report[key] as int) >= 0)) {
          _close();
          toast(t('verified212'));
          return;
        }
        setState(() {
          _inspection = {for (final key in counters) key: report[key]};
          _step = 'inspection';
        });
      } else {
        toast(t(backupErrorKey(null)));
      }
    });
  }

  Future<void> _restore() async {
    if (!_restoreOk || _step != 'restore') return;
    setState(() {
      _busy = true;
      _restoreError = '';
    });
    try {
      final restored = widget.onRestored;
      final result = await api.restoreBackup(
        _restoreCode.text.replaceAll(RegExp(r'\D'), ''),
      );
      if (mounted) _close();
      await restored?.call(result['trial'] as String?);
    } catch (e) {
      final code = e is bridge.MeshError
          ? e.code
          : e is RipploError
          ? e.code
          : null;
      if (mounted && code != 'cancelled') {
        setState(() => _restoreError = t(backupErrorKey(code)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _archiveButton() => RBtn(
    text: t('checkBackup212'),
    kind: RBtnKind.ghost,
    block: true,
    onTap: _busy ? null : () => _openArchive('verifyArchive'),
  );

  Widget _restoreButton() => RBtn(
    icon: LucideIcons.historyClock,
    text: t('restoreFromBackup'),
    kind: RBtnKind.ghost,
    block: true,
    onTap: _busy ? null : _askRestore,
  );

  Future<void> _enable() => _reveal(setup: true);
  Future<void> _show() => _reveal(setup: false);

  Future<void> _reveal({required bool setup}) => _run(() async {
    final mesh = _mesh;
    setState(() {
      _activating = true;
      _activationError = null;
    });
    try {
      final methods = await mesh.authAvailable().timeout(
        const Duration(seconds: 10),
      );
      if (!mounted || _hidden) return;
      if (!methods.biometric && !methods.deviceCredential) {
        setState(() => _activationError = 'screenLockRequired');
        toast(t('screenLockRequired'));
        return;
      }
      final privacy = mesh as bridge.RecoveryPrivacy;
      await _window.protect(privacy).timeout(const Duration(seconds: 10));
      if (!mounted || _hidden) return;
      // Do not generate a second secret after an interrupted enrolment.
      final status = await mesh.backupStatus().timeout(
        const Duration(seconds: 10),
      );
      if (!mounted || _hidden) return;
      final enabled = status['enabled'] == true;
      final code =
          await (setup && !enabled
                  ? mesh.backupEnable()
                  : mesh.backupShowCode())
              .timeout(const Duration(minutes: 2));
      if (!mounted || _hidden) return;
      if (!RegExp(r'^[0-9]{30}$').hasMatch(code)) throw StateError('bad_code');
      setState(() {
        _code = code;
        _setup =
            setup || (status['folder'] == null && (status['lastAt'] ?? 0) == 0);
        _step = 'code';
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _activationError = backupErrorKey(
            e is bridge.MeshError ? e.code : null,
          ),
        );
      }
      rethrow;
    } finally {
      if (_step != 'code') _window.release();
      if (mounted) {
        setState(() {
          _activating = false;
          if (_hidden) _activationError ??= 'backupIdentity';
        });
        if (setup) unawaited(_refresh());
      }
    }
  });

  void _stopSaving() {
    _saveTimer?.cancel();
    _saveCode.clear();
    _saving = false;
  }

  void _wrote() => setState(() {
    _stopSaving();
    _check = '';
    _input.clear();
    _step = 'check';
  });

  void _verify() {
    if (!mounted || _step != 'check' || _code.isEmpty) return;
    if (_check.replaceAll(RegExp(r'\D'), '') != _groups.last) {
      toast(t('codeMismatch'));
      return;
    }
    setState(() {
      _code = '';
      _check = '';
      _input.clear();
      _window.release();
      _step = 'folder';
    });
  }

  Future<void> _create(String mode) async {
    if (mounted) setState(() => _failure = null);
    try {
      final saved = await saveBackup(
        _mesh,
        mode,
        widget.backupMeta?.call() ?? const {},
      );
      if (saved && mounted) toast(t('backupDone'));
    } finally {
      if (mounted) await _refresh();
    }
  }

  Future<void> _folder() => _run(() async {
    final metadata = widget.backupMeta?.call() ?? const <String, Object?>{};
    final mesh = _mesh;
    await mesh.backupChooseFolder();
    // Android resumes before the folder permission has necessarily been
    // stored. Request an idempotent first export even if the card was closed.
    if (mounted) _close();
    try {
      final saved = await saveBackup(mesh, 'auto', metadata);
      if (saved && mounted) toast(t('backupDone'));
    } finally {
      if (mounted) await _refresh();
    }
  });

  Future<void> _now([String mode = 'now']) => _run(() async {
    if (!await _mesh.authenticate(t('unlockReason'))) {
      throw const bridge.MeshError('auth_failed', 'auth_failed');
    }
    if (mounted) await _create(mode);
  });

  void _off() => ui.confirm = ConfirmRequest(
    title: t('backupOff'),
    text: t('backupOffConfirm'),
    ok: t('backupOff'),
    danger: true,
    onOk: () => _run(() async {
      await _mesh.backupDisable();
      await _refresh();
    }),
  );

  Widget _bold(String text) => Text(
    text,
    style: rs(context, RipploText.body.copyWith(fontWeight: FontWeight.w700)),
  );

  Widget _hint(String text) =>
      Text(text, style: rs(context, RipploText.rowHint, context.rc.text2));

  Widget _acts(List<Widget> kids) => Row(
    children: gapped([for (final k in kids) Expanded(child: k)], kRowGap),
  );

  Widget _stack(List<Widget> kids) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: gapped(kids, 12, vertical: true),
  );

  Widget _codeGrid() {
    final c = context.rc;
    return Semantics(
      label: t('codeTitle'),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        alignment: Alignment.center,
        decoration: c.control(c.surface2, radius: kRadiusField),
        child: Text(
          _groups.join(' '),
          textAlign: TextAlign.center,
          style: monoStyle(
            context,
            const TextStyle(
              fontSize: 20,
              height: 1.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Timer? _saveTimer;

  void _requestSave() {
    if (_saving || _step != 'code') return;
    setState(() => _saving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _saving && _step == 'code') _saveToManager();
    });
  }

  void _later(int ms, void Function() fn) {
    _saveTimer = Timer(Duration(milliseconds: ms), () {
      if (mounted && _step == 'code') fn();
    });
  }

  void _saveToManager() {
    _userNode.requestFocus();
    _later(150, () {
      _saveNode.requestFocus();
      _later(150, () {
        final text = _groups.join(' ');
        _saveCode.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        _later(300, () {
          TextInput.finishAutofillContext(shouldSave: true);
          setState(_stopSaving);
        });
      });
    });
  }

  TextInputFormatter _lock(String Function() value) =>
      TextInputFormatter.withFunction(
        (old, next) => next.text == value() || next.text.isEmpty ? next : old,
      );

  Widget _saveFields() => AutofillGroup(
    onDisposeAction: AutofillContextAction.cancel,
    child: _stack([
      ExcludeSemantics(
        child: IgnorePointer(
          child: SizedBox(
            height: 1,
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: 0,
              maxHeight: 160,
              child: Opacity(
                opacity: 0,
                child: _stack([
                  RField(
                    controller: _saveUser,
                    focusNode: _userNode,
                    autofillHints: const [AutofillHints.username],
                    inputFormatters: [_lock(() => _saveUser.text)],
                  ),
                  RField(
                    controller: _saveCode,
                    focusNode: _saveNode,
                    obscure: true,
                    keyboardType: TextInputType.visiblePassword,
                    autofillHints: const [AutofillHints.newPassword],
                    inputFormatters: [_lock(() => _groups.join(' '))],
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    ]),
  );

  Future<void> _copyCode() async {
    final privacy = _window.privacy;
    if (privacy == null || _step != 'code') return;
    try {
      await privacy.copyRecovery(_code);
      if (mounted) toast(t('codeCopied'));
    } catch (_) {
      if (mounted) toast(t('bk_failed'));
    }
  }

  List<Widget> _body() {
    if (!_mesh.isNative) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FracText(
            t('backupWeb'),
            rs(context, RipploText.rowHint, context.rc.text2),
            dy: -2,
          ),
        ),
      ];
    }
    switch (_step) {
      case 'code':
        return [
          _bold(t('codeTitle')),
          const SizedBox(height: 12),
          _codeGrid(),
          const SizedBox(height: 12),
          RBtn(
            text: t('codeCopy'),
            block: true,
            kind: RBtnKind.ghost,
            onTap: _copyCode,
          ),
          const SizedBox(height: 12),
          RBtn(
            text: t('saveRecovery'),
            block: true,
            kind: RBtnKind.ghost,
            onTap: _saving ? null : _requestSave,
          ),
          if (_saving) _saveFields(),
          const SizedBox(height: 12),
          if (_setup) ...[
            _hint(t('codeWarn')),
            _hint(t('backupSeparate')),
            const SizedBox(height: 12),
            RBtn(text: t('codeWritten'), block: true, onTap: _wrote),
          ] else
            RBtn(text: t('done'), block: true, onTap: _close),
        ];
      case 'check':
        return [
          _stack([
            _bold(t('codeCheckTitle')),
            _hint(t('codeCheckHint')),
            RField(
              controller: _input,
              obscure: true,
              maxLength: 5,
              keyboardType: TextInputType.number,
              label: t('codeCheckTitle'),
              onChanged: (v) => setState(() => _check = v),
              onSubmitted: (_) => _verify(),
            ),
            _acts([
              RBtn(
                text: t('back'),
                kind: RBtnKind.ghost,
                block: true,
                onTap: () => setState(() => _step = 'code'),
              ),
              RBtn(
                text: t('continue'),
                block: true,
                onTap: _check.length < 5 ? null : _verify,
              ),
            ]),
          ]),
        ];
      case 'inspection':
        final incomplete = _inspection['missing'] != 0 || _inspection['orphaned'] != 0;
        return [
          _bold(t(incomplete ? 'backupPartial229' : 'verified212')),
          _hint(t('backupReport229', _inspection)),
          if (_inspection['external'] != 0) _hint(t('backupExternal229')),
          RBtn(text: t('done'), block: true, onTap: _close),
        ];
      case 'verifyArchive':
      case 'restore':
        final verify = _step == 'verifyArchive';
        return [
          _stack([
            _bold(t(verify ? 'checkBackup212' : 'restoreFromBackup')),
            if (!verify) _hint(t('restoreHint')),
            _hint(t('backupSeparate')),
            RField(
              controller: _restoreCode,
              obscure: true,
              hint: t('recoveryCode'),
              label: t('recoveryCode'),
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.password],
              onChanged: _onRestoreCode,
              onSubmitted: (_) => verify ? _verifyArchive() : _restore(),
            ),
            if (_restoreError.isNotEmpty)
              Text(
                _restoreError,
                style: rs(context, RipploText.body, context.rc.danger),
              ),
            _acts([
              RBtn(
                text: t('back'),
                kind: RBtnKind.ghost,
                block: true,
                onTap: _busy ? null : _close,
              ),
              RBtn(
                text: t(verify ? 'checkBackup212' : 'restore'),
                block: true,
                onTap: _restoreOk ? (verify ? _verifyArchive : _restore) : null,
              ),
            ]),
          ]),
        ];
      case 'folder':
        return [
          _stack([
            _bold(t('folderTitle')),
            _hint(t('folderHint')),
            _acts([
              RBtn(
                text: t('notNow'),
                kind: RBtnKind.ghost,
                block: true,
                onTap: _close,
              ),
              RBtn(
                text: t('chooseFolder'),
                block: true,
                onTap: _busy ? null : _folder,
              ),
            ]),
          ]),
        ];
    }
    if (_status['enabled'] != true) {
      return [
        _stack([
          _hint(t('backupIntro')),
          RBtn(
            text: t('backupEnable'),
            block: true,
            onTap: _busy ? null : _enable,
          ),
          _restoreButton(),
          if (_mesh is bridge.MeshBridge) _archiveButton(),
        ]),
      ];
    }
    final lastAt = _status['lastAt'];
    final folder = _status['folder'];
    final body = rs(context, RipploText.body);
    return [
      _stack([
        Text.rich(
          TextSpan(
            style: body,
            children: [
              TextSpan(
                text: lastAt is num && lastAt != 0
                    ? t('backupLast', {'time': localeDateTime(lastAt.toInt())})
                    : t('backupNever'),
              ),
              const TextSpan(text: '\n'),
              TextSpan(
                text: folder is String && folder.isNotEmpty
                    ? t('backupFolder', {'name': folder})
                    : t('backupNoFolder'),
                style: rs(context, RipploText.rowHint, context.rc.text2),
              ),
            ],
          ),
        ),
        _hint(t('codeWarn')),
        if (folder is String)
          RBtn(
            text: t('bk_as'),
            block: true,
            kind: RBtnKind.ghost,
            onTap: _busy ? null : () => _now('pick'),
          ),
        _acts([
          RBtn(text: t('backupNow'), block: true, onTap: _busy ? null : _now),
          RBtn(
            text: t('chooseFolder'),
            kind: RBtnKind.ghost,
            block: true,
            onTap: _busy ? null : _folder,
          ),
        ]),
        _acts([
          RBtn(
            text: t('showCode'),
            kind: RBtnKind.ghost,
            block: true,
            onTap: _busy ? null : _show,
          ),
          RBtn(
            text: t('backupOff'),
            kind: RBtnKind.danger,
            block: true,
            onTap: _busy ? null : _off,
          ),
        ]),
        _restoreButton(),
        if (_mesh is bridge.MeshBridge) _archiveButton(),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: locale,
    builder: (context, _) => RBlock(
      children: [
        if (widget.showTitle) SectionHead(t('backup')),
        RCard(
          pad: true,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_activating) ...[
                  const LinearProgressIndicator(),
                  Semantics(
                    liveRegion: true,
                    child: _hint(t('backupPreparing')),
                  ),
                  _hint(t('backupIdentity')),
                ],
                if (_activationError != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      t(_activationError!),
                      style: rs(context, RipploText.rowHint, context.rc.danger),
                    ),
                  ),
                if (_progress != null) _hint(t(_progress!)),
                if (_failure != null)
                  Text(
                    t(_failure!),
                    style: rs(context, RipploText.rowHint, context.rc.danger),
                  ),
                ..._body(),
              ],
            ),
          ],
        ),
      ],
    ),
  );
}
