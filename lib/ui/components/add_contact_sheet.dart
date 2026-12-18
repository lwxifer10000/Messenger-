import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../crypto/contact_card_codec.dart'
    show RipploError, shareInviteLink, parseRemoteInvite, parseLink, formatId;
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

class _AddContactSheetState extends State<AddContactSheet> {
  static const _cycle = Duration(milliseconds: 700);

  final _pasted = TextEditingController();
  String _tab = 'code';
  List<String> _parts = const [];
  String _link = '';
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
    _seen = ui.add;
    _applyRequest();
    _sync();
    ui.addListener(_onUi);
  }

  @override
  void dispose() {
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
    if (ui.add == null || _tab != 'code') return;
    _link = widget.inviteLink?.call() ?? api.myInviteLink();
    _parts = splitLink(_link);
    _frame = 0;
    if (_parts.length > 1) {
      _timer = Timer.periodic(_cycle, (_) {
        if (mounted) setState(() => _frame = (_frame + 1) % _parts.length);
      });
    }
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
        final online = parseRemoteInvite(text) != null;
        if (online && !await _ensureRelay()) {
          _busy = false;
          return;
        }
        final c = await api.addContactFromLink(text, via);
        unawaited(HapticFeedback.lightImpact());
        toast(t('added'));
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
      (widget.state == null ? api.core.mobile.pendingInvites : 0);

  Future<void> _revoke() async {
    if (_sharing || !_confirmRevoke) return;
    setState(() {
      _confirmRevoke = false;
      _sharing = true;
    });
    try {
      await (widget.pending?.revoke() ?? api.core.mobile.revokeInvites());
    } catch (_) {
      if (mounted) toast(t('msgActionError'));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<bool> _ensureRelay() async {
    final relay = api.core.mobile;
    if (!relay.supported ||
        _state.devCrypto ||
        _state.insecureStorage ||
        relay.offline ||
        api.core.internet.radioOnly) {
      throw RipploError('invite_network');
    }
    if (!relay.enabled) await enableSimplexRelay(context, invitation: true);
    return mounted &&
        identical(_seen, ui.add) &&
        relay.enabled &&
        relay == api.core.mobile;
  }

  Future<void> _share({bool install = false, bool local = false}) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final String text;
      if (install) {
        text = 'Messenger · Android 12+ ARM64\n$projectUrl/releases';
      } else if (local || widget.inviteLink != null) {
        text =
            '${t('inviteShareText')}\n${shareInviteLink(widget.inviteLink?.call() ?? api.myInviteLink())}';
      } else {
        if (!await _ensureRelay()) return;
        final relay = api.core.mobile;
        final url = await relay.createInvite();
        if (!mounted || !identical(_seen, ui.add)) {
          await relay.revokeInvites(ticket: parseRemoteInvite(url)!.ticket);
          return;
        }
        // Once Android displays the share sheet, a dismissal can also
        // mean the user copied the link. Keep it until explicit revocation.
        text = '${t('inviteShareText')}\n$url';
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

  Widget _codeTab(BuildContext context) {
    final c = context.rc;
    final profile = _state.profile;
    final unused = _verify ? 0 : _unused;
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
        RCard(
          pad: true,
          children: [
            Column(
              children: [
                Row(
                  children: [
                    Avatar(
                      name: profile?.name,
                      photo: profile?.avatar,
                      size: 44,
                    ),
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
                const SizedBox(height: 14),
                if (_parts.isNotEmpty)
                  LayoutBuilder(
                    builder: (context, box) => QrView(
                      _parts[_frame],
                      width: box.maxWidth.clamp(0, 280).toDouble(),
                      padding: 14,
                      radius: 16,
                      semanticLabel: t('myCode'),
                    ),
                  ),
                if (_parts.length > 1) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: gapped([
                      for (var i = 0; i < _parts.length; i++)
                        Container(
                          width: 18,
                          height: 5,
                          decoration: BoxDecoration(
                            color: i == _frame
                                ? c.action
                                : c.text2.withValues(alpha: .28),
                            borderRadius: BorderRadius.circular(4),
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
          ],
        ),
        const SizedBox(height: 10),
        RBtn(
          block: true,
          icon: LucideIcons.send,
          onTap: _sharing ? null : _share,
          text: t(_sharing ? 'mobileBusy' : 'inviteFriend'),
        ),
        const SizedBox(height: 5),
        Text(
          t('inviteHint'),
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
              LucideIcons.users,
              t('inviteLocal'),
              subtitle: RHint(t('inviteLocalHint')),
              opens: true,
              onTap: () => _share(local: true),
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
                (text) => unawaited(_handle(text, 'qr')),
                () => toast(t('cameraDenied')),
              ),
              CustomPaint(painter: _Viewfinder(c.accent)),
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
        RHint(t('invitePasteHint')),
        const SizedBox(height: 12),
        Theme(
          data: th.copyWith(
            textTheme: th.textTheme.copyWith(
              bodyLarge: th.textTheme.bodyLarge?.copyWith(letterSpacing: 0),
            ),
          ),
          child: RField(
            controller: _pasted,
            hint: t('pasteLink'),
            label: t('pasteLink'),
            keyboardType: TextInputType.url,
          ),
        ),
        const SizedBox(height: 12),
        if (contact != null) ...[
          if (contact.online) ...[
            RHint(t('smpJoinHint')),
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
            RBtn(kind: RBtnKind.ghost, onTap: _paste, child: _up(t('paste'))),
            RBtn(
              onTap: contact == null
                  ? null
                  : () => unawaited(_handle(_pasted.text.trim(), 'link')),
              child: _up(t('add')),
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
              padding: const EdgeInsets.only(bottom: 16),
              child: RSeg<String>(
                options: [
                  ('code', t('myCode')),
                  ('scan', t('scan')),
                  ('paste', t('pasteLink')),
                ],
                value: _tab,
                onChanged: _setTab,
              ),
            ),
          if (_tab == 'code')
            _codeTab(context)
          else if (_tab == 'scan') ...[
            if (_verify) RSheetText(t('scanSafetyHint')),
            _scanTab(context),
          ] else
            _pasteTab(context),
        ],
      );
    },
  );
}

Widget _up(String text) =>
    Transform.translate(offset: const Offset(0, -.5), child: Text(text));

class _Viewfinder extends CustomPainter {
  _Viewfinder(this.accent);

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
        ..strokeWidth = 3
        ..color = accent,
    );
  }

  @override
  bool shouldRepaint(_Viewfinder old) => old.accent != accent;
}
