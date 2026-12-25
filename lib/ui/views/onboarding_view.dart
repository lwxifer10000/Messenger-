import 'package:material_ui/material_ui.dart';

import '../components/app_icon.dart';
import '../components/recovery_window.dart';
import '../../core/app_instances.dart' as api;
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../translations.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../data/backup_metadata.dart';
import '../shared_widgets.dart';

class OnboardingView extends StatefulWidget {
  const OnboardingView({super.key, this.native, this.onRestored});

  final bool? native;
  final Future<void> Function(String?)? onRestored;

  @override
  State<OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends State<OnboardingView>
    with WidgetsBindingObserver {
  final _name = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  bool _restoring = false;
  bool _hidden = false;
  final _window = RecoveryWindow();
  String _error = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _hidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (_hidden && _code.text.isNotEmpty) setState(() => _code.clear());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _window.release();
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _openRestore() async {
    if (_busy || _hidden || _restoring) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _window.protect(mesh as RecoveryPrivacy);
      if (mounted && !_hidden) setState(() => _restoring = true);
    } catch (_) {
      if (mounted) setState(() => _error = t('recoveryWindowFailed'));
    } finally {
      if (!_restoring) _window.release();
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cancelRestore() {
    if (_busy) return;
    setState(() {
      _code.clear();
      _restoring = false;
      _error = '';
    });
    _window.release();
  }

  bool get _nameOk => !_restoring && _name.text.trim().isNotEmpty && !_busy;
  bool get _codeOk =>
      _code.text.replaceAll(RegExp(r'\D'), '').length == 30 && !_busy;

  Future<void> _go() async {
    if (!_nameOk) return;
    setState(() => _busy = true);
    try {
      await api.createProfile(_name.text.trim());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (!_codeOk) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final restored = widget.onRestored;
      final result = await api.restoreBackup(
        _code.text.replaceAll(RegExp(r'\D'), ''),
      );
      await restored?.call(result['trial'] as String?);
    } catch (e) {
      final code = e is MeshError
          ? e.code
          : e is RipploError
          ? e.code
          : null;
      if (mounted && code != 'cancelled') {
        setState(() => _error = t(backupErrorKey(code)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onCode(String v) {
    final g = groupCode(v);
    if (g != v) {
      _code.value = TextEditingValue(
        text: g,
        selection: TextSelection.collapsed(offset: g.length),
      );
    }
    setState(() => _error = '');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: locale,
    builder: (context, _) {
      final c = context.rc;
      final native = widget.native ?? mesh.isNative;
      return ScrollCenter(
        children: [
          Lucide(
            LucideIcons.keyRound,
            size: 44,
            strokeWidth: kIconStroke,
            color: c.actionText,
          ),
          Text(t('welcome'), style: brandH1(context)),
          RCenterText(t('onboardHint')),
          if (!_restoring)
            Narrow(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: gapped(
                  [
                    RField(
                      controller: _name,
                      maxLength: 32,
                      hint: t('yourName'),
                      label: t('yourName'),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _go(),
                    ),
                    RBtn(
                      text: t('generateIdentity'),
                      onTap: _nameOk ? _go : null,
                    ),
                  ],
                  12,
                  vertical: true,
                ),
              ),
            ),
          if (!_restoring && _error.isNotEmpty)
            Narrow(
              child: Text(
                _error,
                textAlign: TextAlign.center,
                style: rs(context, RipploText.body, c.danger),
              ),
            ),
          if (native && _restoring)
            Narrow(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: gapped(
                  [
                    Text(
                      t('restoreHint'),
                      textAlign: TextAlign.center,
                      style: rs(context, RipploText.body, c.text2),
                    ),
                    RField(
                      controller: _code,
                      obscure: true,
                      hint: t('recoveryCode'),
                      label: t('recoveryCode'),
                      keyboardType: TextInputType.number,
                      autofillHints: const [AutofillHints.password],
                      onChanged: _onCode,
                      onSubmitted: (_) => _restore(),
                    ),
                    if (_error.isNotEmpty)
                      Text(
                        _error,
                        textAlign: TextAlign.center,
                        style: rs(context, RipploText.body, c.danger),
                      ),
                    RBtn(text: t('restore'), onTap: _codeOk ? _restore : null),
                    RBtn(
                      text: t('cancel'),
                      kind: RBtnKind.ghost,
                      onTap: _busy ? null : _cancelRestore,
                    ),
                  ],
                  12,
                  vertical: true,
                ),
              ),
            )
          else if (native)
            Narrow(
              child: RBtn(
                text: t('restoreFromBackup'),
                kind: RBtnKind.ghost,
                onTap: _busy ? null : _openRestore,
              ),
            ),
        ],
      );
    },
  );
}
