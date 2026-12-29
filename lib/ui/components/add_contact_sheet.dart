import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../crypto/contact_card_codec.dart'
    show RipploError, pairedQr, readPairedQr, shareInviteLink, parseRemoteInvite, parseLink, formatId;
import '../../services/app_updater.dart' show projectUrl;
import '../../translations.dart';
import '../qr_code_encoder.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';
import '../../util/qr_multipart_codec.dart';
import 'qr_scanner.dart';
import 'relay_consent.dart';

typedef ScannerBuilder =
    Widget Function(ValueChanged<String> onCode, VoidCallback onError);

Widget _defaultScanner(ValueChanged<String> onCode, VoidCallback onError) =>
    QrScanner(onCode: onCode, onError: onError);

class AddContactSheet extends StatefulWidget {
  const AddContactSheet({
    super.key,
    this.state,
    this.onOpenContact,
    this.inviteLink,
    this.pending,
    this.scanner = _defaultScanner,
  });

  final RipploState? state;
  final ValueChanged<String>? onOpenContact;
  final String Function()? inviteLink;
  final ScannerBuilder scanner;
  final ({int Function() count, Future<void> Function() revoke})? pending;

  @override
  State<AddContactSheet> createState() => _AddContactSheetState();
}

class _AddContactSheetState extends State<AddContactSheet>
    with WidgetsBindingObserver {
  static const _cycle = Duration(milliseconds: 700);

  final _pasted = TextEditingController();
  String _tab = 'code';
  List<String> _parts = const [];
  String _link = '';
  String? _onlineCode;
  bool _localOnly = false, _preparing = false, _qrFailed = false;
  int _revision = 0;
  bool get _live => widget.inviteLink == null && identical(_state, api.state) &&
      _state.ready && !_state.insecureStorage && api.core.mobile.supported;
  bool get _online => _live && !_localOnly && api.core.mobile.enabled &&
      !api.core.mobile.offline && !api.core.internet.radioOnly;

  void _display(String value) {
    _timer?.cancel();
    _timer = null;
    _parts = value.length <= partSize ? [value] : splitLink(value);
    _frame = 0;
    _cycleIfVisible();
  }

  Future<bool> _waitForTor(bool Function() current) async {
    final relay = api.core.mobile;
    for (var i = 0; i < 120 && current(); i++) {
      if (!relay.enabled || relay.offline || relay.unsupportedBridge ||
          api.core.internet.radioOnly) {
        return false;
      }
      if (relay.torReady) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return current() && relay.torReady;
  }

  Future<void> _prepareQr(int rev) async {
    bool current() => mounted && rev == _revision && _tab == 'code' &&
        ui.add != null && identical(ui.add, _seen) && !_verify && _online;
    try {
      final relay = api.core.mobile;
      if (!await _waitForTor(current) || !current()) return;
      final code = await relay.contactInvitation();
      if (!relay.invitationActive(code)) return;
      final combined = current() ? pairedQr(_link, code) : null;
      if (combined == null || combined.length > 20 * partSize) {
        final ticket = parseRemoteInvite(code)?.ticket;
        if (ticket != null) await relay.revokeInvites(ticket: ticket);
        return;
      }
      _onlineCode = code;
      _display(combined);
    } catch (_) {
      // Preserve the local card and allow an explicit retry.
    } finally {
      if (mounted && rev == _revision) {
        setState(() {
          _preparing = false;
          _qrFailed = _onlineCode == null;
          if (_qrFailed) _display(_link);
        });
      }
    }
  }

  Future<void> _toggleQr() async {
    final request = _seen;
    if (!_localOnly && (_preparing || _onlineCode != null)) {
      _localOnly = true;
    } else {
      if (!api.core.mobile.enabled) await enableSimplexRelay(context);
      if (!mounted || request != _seen || !api.core.mobile.enabled) return;
      _localOnly = false;
      api.core.mobile.reconnect();
    }
    setState(_sync);
  }
  int _frame = 0;
  String _progress = '';
  bool _busy = false;
  Assembler _assembler = createAssembler();
  Timer? _timer;
  Object? _seen;

  RipploState get _state => widget.state ?? api.state;
  bool get _verify => ui.add?.verify ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seen = ui.add;
    _applyRequest();
    _sync();
    ui.addListener(_onUi);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ui.removeListener(_onUi);
    _timer?.cancel();
    _pasted.dispose();
    super.dispose();
  }

  void _applyRequest() {
    if (ui.add == null) return;
    _pasted.text = ui.add?.invitation ?? '';
    _tab = _verify
        ? 'scan'
        : _pasted.text.isEmpty
        ? 'code'
        : 'paste';
  }

  void _onUi() {
    if (identical(ui.add, _seen)) return;
    _seen = ui.add;
    setState(() {
      _pasted.clear();
      _onlineCode = null;
      _localOnly = false;
      _applyRequest();
      _sync();
    });
  }

  void _setTab(String tab) => setState(() {
    _tab = tab;
    _sync();
  });

  void _sync() {
    _timer?.cancel();
    _timer = null;
    _busy = false;
    _confirmRevoke = false;
    _progress = '';
    _assembler = createAssembler();
    final rev = ++_revision;
    _preparing = _qrFailed = false;
    if (ui.add == null || _tab != 'code') return;
    _link = widget.inviteLink?.call() ?? api.myInviteLink();
    if (_online && !_verify) {
      final cached = _onlineCode;
      if (cached != null && api.core.mobile.invitationActive(cached)) {
        _display(pairedQr(_link, cached));
        return;
      }
      _onlineCode = null;
      _preparing = true;
      _parts = const [];
      scheduleMicrotask(() => _prepareQr(rev));
    } else {
      _display(_link);
    }
  }

  bool _visible = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _cycleIfVisible();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _cycleIfVisible();
  void _cycleIfVisible() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_visible ||
        (state != null && state != AppLifecycleState.resumed) ||
        ui.add == null ||
        _tab != 'code' ||
        _parts.length < 2) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(_cycle, (_) {
      if (mounted) setState(() => _frame = (_frame + 1) % _parts.length);
    });
  }

  void _close() {
    _timer?.cancel();
    _timer = null;
    ui.add = null;
  }

  void _unbusy() =>
      Timer(const Duration(milliseconds: 1500), () => _busy = false);

  Future<void> _handle(String raw, String via) async {
    if (_busy) return;
    final part = _assembler.add(raw);
    var text = raw;
    if (part != null) {
      final have = part['have'];
      if (have != null) setState(() => _progress = '$have/${part['total']}');
      if (part['bad'] == true) {
        toast(t('err_bad_checksum'));
        setState(() => _progress = '');
      }
      final link = part['link'];
      if (link == null) return;
      text = link as String;
      setState(() => _progress = '');
    }
    _busy = true;
    try {
      final code = readPairedQr(text);
      if (code.remote != null) {
        text = _verify || !_live || api.core.mobile.offline ||
            api.core.internet.radioOnly ? code.local : code.remote!;
      }
      if (_verify) {
        final ok = await api.verifyByQr(ui.add!.id!, text);
        if (ok) unawaited(HapticFeedback.lightImpact());
        toast(ok ? t('verifiedOk') : t('verifyMismatch'));
        if (!ok) {
          _unbusy();
          return;
        }
        _close();
      } else {
        // A scanned online link needs the same explicit Add as a deep link.
        final remote = parseRemoteInvite(text);
        if (remote != null && _tab != 'paste') {
          _pasted.text = text;
          _setTab('paste');
          return;
        }
        final revision = _revision;
        final input = _pasted.text;
        bool current() => mounted && revision == _revision &&
            identical(ui.add, _seen) && _pasted.text == input;
        if (remote != null && !api.core.mobile.enabled) {
          final request = _seen;
          await enableSimplexRelay(context);
          if (!mounted || !identical(request, ui.add) || !api.core.mobile.enabled) {
            _busy = false;
            return;
          }
        }
        if (remote != null && _live) {
          if (!api.core.mobile.torReady) toast(t('torPending'));
          final ready = await _waitForTor(current);
          if (!current() || !ready) {
            if (current()) toast(t('err_invite_network'));
            if (mounted && revision == _revision) _busy = false;
            return;
          }
        }
        final c = await api.addContactFromLink(text, via);
        if (!mounted || revision != _revision) return;
        unawaited(HapticFeedback.lightImpact());
        toast(t(remote != null && _live && api.core.mobile.joining(remote.id)
            ? 'smpJoining208' : 'added'));
        _close();
        if (c != null) widget.onOpenContact?.call(c.id);
      }
    } catch (e) {
      toast(t('err_${e is RipploError ? e.code : 'bad_link'}'));
      _unbusy();
    }
  }

  bool _sharing = false;
  bool _confirmRevoke = false;
  int get _unused =>
      widget.pending?.count() ??
      (_live ? api.core.mobile.pendingInvites : 0);

  Future<void> _revoke() async {
    if (_sharing || !_confirmRevoke) return;
    setState(() {
      _confirmRevoke = false;
      _sharing = true;
    });
    try {
      await (widget.pending?.revoke() ?? api.core.mobile.revokeInvites());
      if (mounted && _live) {
        _localOnly = true;
        _onlineCode = null;
        _sync();
      }
    } catch (_) {
      if (mounted) toast(t('msgActionError'));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _share({bool install = false}) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final String text;
      if (install) {
        text = 'Messenger · Android 12+ ARM64\n$projectUrl/releases';
      } else {
        final request = _seen;
        final rev = _revision;
        bool current() => mounted && rev == _revision && _live &&
            identical(request, ui.add) && !_verify && !_localOnly;
        final local = widget.inviteLink;
        // The global disclosure includes existing contacts. Offline QR and
        // verification remain independent of relay consent.
        if (local == null && _live && !_verify && !_localOnly &&
            !api.core.mobile.offline && !api.core.internet.radioOnly) {
          final mobile = api.core.mobile;
          if (mobile.supported && !mobile.enabled && !mobile.offline &&
              !api.core.internet.radioOnly && !_state.insecureStorage) {
            await enableSimplexRelay(context);
            if (!mounted || !identical(request, ui.add) || _verify || !mobile.enabled) return;
          }
          final ready = await _waitForTor(current);
          if (!current()) return;
          if (!ready) throw RipploError('invite_network');
        }
        final link = local != null
            ? shareInviteLink(local())
            : _localOnly
                ? shareInviteLink(_link)
                : _online && _onlineCode != null && api.core.mobile.invitationActive(_onlineCode!)
                    ? _onlineCode!
                    : await api.core.mobile.contactInvitation();
        if (!mounted || !identical(request, ui.add) || _verify) return;
        text = '${t("inviteShareText")}\n$link';
      }
      final result = await SharePlus.instance.share(
        ShareParams(title: 'Messenger', text: text),
      );
      if (result.status == ShareResultStatus.unavailable && mounted) {
        toast(t('inviteFailed'));
      }
    } on RipploError catch (e) {
      if (mounted) toast(t('err_${e.code}'));
    } catch (_) {
      if (mounted) toast(t('inviteFailed'));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _paste() async {
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      if (d?.text != null) _pasted.text = d!.text!;
    } catch (_) {}
  }

  Widget _tabs(BuildContext context) {
    final c = context.rc;
    final duration = motion(context, kMotion);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (id, label, icon) in [
              ('code', 'myCode', LucideIcons.qrCode),
              ('scan', 'scan', LucideIcons.scanFrame),
              ('paste', 'pasteLink', LucideIcons.copy),
            ])
              Expanded(
                child: Pressable(
                  radius: 18,
                  selected: _tab == id,
                  onTap: () {
                    if (_tab != id) {
                      _setTab(id);
                    }
                  },
                  builder: (ctx, down) {
                    final active = _tab == id;
                    final color = active ? c.actionText : c.text2;
                    return AnimatedScale(
                      scale: down ? .96 : 1,
                      duration: duration,
                      child: AnimatedContainer(
                        duration: duration,
                        curve: kMotionCurve,
                        padding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 3,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              c.action.withValues(alpha: active ? .21 : 0),
                              c.action.withValues(alpha: active ? .05 : 0),
                            ],
                          ),
                          border: Border.all(
                            color: c.actionText.withValues(
                              alpha: active ? .45 : 0,
                            ),
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedScale(
                              duration: duration,
                              scale: active ? 1 : .88,
                              child: Lucide(icon, size: 20, color: color),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              t(label),
                              textAlign: TextAlign.center,
                              style:
                                  rs(
                                    ctx,
                                    RipploText.rowHint,
                                    active ? c.text : c.text2,
                                  ).copyWith(
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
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

  Widget _panel(BuildContext context, Widget child) {
    final c = context.rc;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.actionText.withValues(alpha: .18)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(c.action.withValues(alpha: .10), c.surface),
            c.surface,
            c.surface,
          ],
        ),
      ),
      child: child,
    );
  }

  Widget _codeTab(BuildContext context) {
    final c = context.rc;
    final profile = _state.profile;
    final unused = _verify ? 0 : _unused;
    final active = _online && _onlineCode != null &&
        api.core.mobile.invitationActive(_onlineCode!);
    final stale = !_localOnly && _onlineCode != null && !active;
    if (stale) {
      final rev = _revision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || rev != _revision || _onlineCode == null) return;
        setState(() {
          _onlineCode = null;
          _localOnly = true;
          _qrFailed = true;
          _display(_link);
        });
      });
    }
    if (_confirmRevoke && unused > 0) {
      return Column(
        children: [
          RCard(
            children: [
              REntry(
                LucideIcons.shieldAlert,
                t('inviteRevokeTitle'),
                subtitle: RHint(t('inviteRevokeHint')),
                iconColor: c.warn,
              ),
            ],
          ),
          const SizedBox(height: 14),
          RSheetActions(
            children: [
              RBtn(
                kind: RBtnKind.ghost,
                text: t('cancel'),
                onTap: () => setState(() => _confirmRevoke = false),
              ),
              RBtn(
                kind: RBtnKind.danger,
                text: t('inviteRevoke'),
                onTap: _revoke,
              ),
            ],
          ),
        ],
      );
    }
    return Column(
      children: [
        _panel(
          context,
          Column(
            children: [
              Row(
                children: [
                  Avatar(name: profile?.name, photo: profile?.avatar, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RLabel(profile?.name ?? ''),
                        Text(
                          profile?.ripploId ?? '',
                          style: monoStyle(
                            context,
                            RipploText.rowHint,
                            c.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_live && !_verify) ...[
                RHint(t(_preparing ? 'torPending' : _qrFailed ? 'smpQrFailed'
                    : active ? 'smpQrBoth' : 'smpQrLocal')),
                if (!api.core.mobile.offline && !api.core.internet.radioOnly)
                  RBtn(kind: RBtnKind.ghost,
                    text: t(!_localOnly && (_preparing || _onlineCode != null)
                        ? 'smpQrLocal' : 'smpQrEnable'),
                    onTap: _sharing ? null : _toggleQr),
              ],
              if (stale) RHint(t('smpQrFailed')),
              if (_parts.isNotEmpty && !stale)
                LayoutBuilder(
                  builder: (context, box) => QrView(
                    _parts[_frame],
                    width: box.maxWidth.clamp(0, 280).toDouble(),
                    padding: 18,
                    radius: 18,
                    semanticLabel: t('myCode'),
                  ),
                ),
              if (_parts.length > 1 && !stale) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: gapped([
                    for (var i = 0; i < _parts.length; i++)
                      Flexible(
                        child: AnimatedContainer(
                          duration: motion(context, kMotion),
                          curve: kMotionCurve,
                          width: i == _frame ? 28 : 12,
                          height: 4,
                          decoration: BoxDecoration(
                            color: i == _frame
                                ? c.action
                                : c.text2.withValues(alpha: .28),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                  ], 4),
                ),
                const SizedBox(height: 10),
                Text(
                  t('codeFramesHint'),
                  textAlign: TextAlign.center,
                  style: rs(context, RipploText.rowHint, c.text2),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        RBtn(
          block: true,
          icon: LucideIcons.send,
          onTap: _sharing || _preparing ? null : _share,
          text: t(_sharing ? 'mobileBusy' : 'inviteFriend'),
        ),
        const SizedBox(height: 5),
        Text(
          t('peerLocal'),
          textAlign: TextAlign.center,
          style: rs(context, RipploText.rowHint, c.text2),
        ),
        const SizedBox(height: 10),
        RCard(
          children: [
            if (unused > 0)
              REntry(
                LucideIcons.shieldCheck,
                t('inviteUnused', {'n': unused}),
                subtitle: RHint(t('inviteManage')),
                opens: true,
                onTap: _sharing
                    ? null
                    : () => setState(() => _confirmRevoke = true),
              ),
            REntry(
              LucideIcons.download,
              t('inviteInstall'),
              subtitle: RHint(t('inviteInstallHint')),
              opens: true,
              onTap: () => _share(install: true),
            ),
          ],
        ),
      ],
    );
  }

  Widget _scanTab(BuildContext context) {
    final session = _assembler;
    bool active() =>
        mounted &&
        ui.add != null &&
        _tab == 'scan' &&
        identical(session, _assembler);
    final c = context.rc;
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: ColoredBox(
          color: c.surface,
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.scanner(
                (text) {
                  if (active()) unawaited(_handle(text, 'qr'));
                },
                () {
                  if (active()) toast(t('cameraDenied'));
                },
              ),
              IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: motion(context, const Duration(milliseconds: 450)),
                  curve: kMotionCurve,
                  builder: (ctx, value, _) =>
                      CustomPaint(painter: _Viewfinder(c.actionText, value)),
                ),
              ),
              if (_progress.isNotEmpty)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x99000000),
                        borderRadius: BorderRadius.circular(kRadiusPill),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Text(
                          t('scanParts', {'n': _progress}),
                          style:
                              rs(
                                context,
                                RipploText.rowHint,
                                const Color(0xFFFFFFFF),
                              ).copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pasteTab(BuildContext context) {
    final th = Theme.of(context);
    final raw = _pasted.text.trim();
    ({String id, String name, bool online})? contact;
    String? error;
    if (raw.isNotEmpty) {
      try {
        if (raw.length > 16384) throw RipploError('bad_link');
        final remote = parseRemoteInvite(raw);
        final card = remote == null ? parseLink(raw) : null;
        final id = remote?.id ?? card!.id;
        if (id == _state.profile?.ripploId) {
          error = t('err_self');
        } else {
          contact = (
            id: id,
            name: remote?.name ?? card!.name,
            online: remote != null,
          );
        }
      } on RipploError catch (e) {
        error = t('err_${e.code}');
      } catch (_) {
        error = t('err_bad_link');
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panel(
          context,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Lucide(
                    LucideIcons.info,
                    size: 18,
                    color: context.rc.actionText,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: RHint(t('invitePasteHint'))),
                ],
              ),
              const SizedBox(height: 12),
              Theme(
                data: th.copyWith(
                  textTheme: th.textTheme.copyWith(
                    bodyLarge: th.textTheme.bodyLarge?.copyWith(
                      letterSpacing: 0,
                    ),
                  ),
                ),
                child: RField(
                  controller: _pasted,
                  hint: t('pasteLink'),
                  label: t('pasteLink'),
                  keyboardType: TextInputType.url,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (contact != null) ...[
          if (contact.online) ...[
            RHint(t('peerLocal')),
            const SizedBox(height: 10),
          ],
          RCard(
            children: [
              REntry(
                LucideIcons.shieldQuestion,
                contact.name,
                subtitle: RHint(
                  '${t('notVerified')} · ${formatId(contact.id)}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (error != null) ...[
          RHint(error, color: context.rc.warn),
          const SizedBox(height: 10),
        ],
        RSheetActions(
          children: [
            RBtn(
              kind: RBtnKind.ghost,
              icon: LucideIcons.copy,
              onTap: _paste,
              text: t('paste'),
            ),
            RBtn(
              onTap: contact == null
                  ? null
                  : () => unawaited(_handle(_pasted.text.trim(), 'link')),
              icon: LucideIcons.plus,
              text: t('add'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, ui, locale, _pasted]),
    builder: (context, _) {
      if (ui.add == null) return const SizedBox.shrink();
      final title = _verify ? t('verifyQr') : t('addContact');
      return RSheet(
        onDismiss: _close,
        label: title,
        children: [
          RActionHeader(title, _close, t('close')),
          if (!_verify)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _tabs(context),
            ),
          // Replace the previous child immediately so a hidden scanner cannot consume a QR.
          TweenAnimationBuilder<double>(
            key: ValueKey(_tab),
            duration: motion(context, kMotion),
            curve: kMotionCurve,
            tween: Tween(begin: 0, end: 1),
            builder: (ctx, value, child) =>
                Opacity(opacity: value, child: child),
            child: switch (_tab) {
              'code' => _codeTab(context),
              'scan' => Column(
                children: [
                  if (_verify) RSheetText(t('scanSafetyHint')),
                  _scanTab(context),
                  if (!_verify)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        t('scanContactHint'),
                        textAlign: TextAlign.center,
                        style: rs(
                          context,
                          RipploText.rowHint,
                          context.rc.text2,
                        ),
                      ),
                    ),
                ],
              ),
              _ => _pasteTab(context),
            },
          ),
        ],
      );
    },
  );
}

class _Viewfinder extends CustomPainter {
  _Viewfinder(this.accent, this.progress);
  final double progress;

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromLTRBR(
      size.width * .18,
      size.height * .18,
      size.width * .82,
      size.height * .82,
      const Radius.circular(18),
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(box),
      Paint()..color = const Color(0x73000000),
    );
    canvas.drawRRect(
      box.deflate(1.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = accent.withValues(alpha: .55),
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = accent;
    for (final x in [-1.0, 1.0]) {
      for (final y in [-1.0, 1.0]) {
        canvas.save();
        canvas.translate(size.width / 2, size.height / 2);
        canvas.scale(x, y);
        final d = size.width * .32 + 8 * (1 - progress);
        canvas.drawPath(
          Path()
            ..moveTo(d - 30, d)
            ..lineTo(d - 16, d)
            ..quadraticBezierTo(d, d, d, d - 16)
            ..lineTo(d, d - 30),
          stroke,
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_Viewfinder old) =>
      old.accent != accent || old.progress != progress;
}
