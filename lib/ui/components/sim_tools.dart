import 'dart:io';
import 'package:flutter/services.dart';
import '../../services/native_sms.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/messenger_core.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

String? normalizePhone(String raw) {
  if (raw.length > 64) return null;
  final phone = raw.replaceAll(RegExp(r'[ ().-]'), '');
  return RegExp(r'^\+?[0-9]{3,15}$').hasMatch(phone) ? phone : null;
}

/// The Android channel opens a dialer or SMS composer. It never sends.
class SimTools extends StatefulWidget {
  const SimTools(
    this.contact,
    this.draft,
    this.close, {
    super.key,
    required this.core,
    this.pending,
    this.callReason,
  });
  static const channel = MethodChannel('messenger/sim');
  final Core core;
  final Contact contact;
  final String draft;
  final Msg? pending;
  final String? callReason;
  final VoidCallback close;
  @override
  State<SimTools> createState() => _SimToolsState();
}

class _SimToolsState extends State<SimTools> {
  late final number = TextEditingController(
    text: widget.contact['simNumber'] as String? ?? '',
  );
  bool busy = false;
  late bool auto = widget.contact['smsFallback'] is int;
  bool get supportsAuto =>
      Platform.isAndroid && menu && !widget.contact.conflict;
  String? issue;
  int? segments;
  bool get menu => widget.pending == null && widget.callReason == null;
  bool get current =>
      mounted &&
      identical(widget.core.state.contact(widget.contact.id), widget.contact) &&
      widget.contact.request == null;

  @override
  void initState() {
    super.initState();
    if (widget.draft.isNotEmpty) estimate();
  }

  Future<void> estimate() async {
    try {
      final result = await SimTools.channel.invokeMethod<int>('segments', {
        'body': widget.draft,
      });
      if (mounted && result != null && result > 0) {
        setState(() => segments = result);
      }
    } catch (_) {
      // The phone's messaging app shows the final encoding and segment count.
    }
  }

  @override
  void dispose() {
    number.dispose();
    super.dispose();
  }

  Future<void> act(String action) async {
    if (busy) return;
    if (!current) {
      widget.close();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      issue = null;
    });
    final peer = widget.contact;
    final core = widget.core;
    final body = widget.draft;
    try {
      if (action == 'pickPhone') {
        final raw = await SimTools.channel.invokeMethod<String>(action);
        if (!current || raw == null) return;
        final picked = normalizePhone(raw);
        if (picked == null) {
          issue = 'simPickError';
        } else {
          if (picked != number.text) auto = false;
          number.text = picked;
        }
        return;
      }
      final phone = normalizePhone(number.text);
      if (phone == null &&
          (action != 'save' || number.text.trim().isNotEmpty)) {
        issue = 'invalidNumber';
        return;
      }
      if (action == 'save') {
        final previous = peer['simNumber'];
        final old = peer['smsFallback'];
        int? sim;
        if (auto && supportsAuto && phone != null) {
          if (!RegExp(r'^\+?[0-9]{7,15}$').hasMatch(phone)) {
            issue = 'invalidNumber';
            return;
          }
          final access = await nativeSms.status();
          if (!current) return;
          if (!access.ready) {
            issue = 'smsNeedRole';
            return;
          }
          sim = access.preferred;
          if (sim == null) {
            issue = 'smsNoSim';
            return;
          }
        }
        peer.put('smsFallback', sim);
        peer.put('simNumber', phone);
        try {
          await core.persistContact(peer);
        } catch (_) {
          peer.put('simNumber', previous);
          peer.put('smsFallback', old);
          issue = 'saveFailed';
          return;
        }
        if (current) {
          widget.close();
          toast(t(phone == null ? 'simRemoved' : 'simSaved'));
        }
        return;
      }
      final msg = widget.pending;
      Future<bool> open(String text) async {
        if (!current || (msg != null && peer.conflict)) return false;
        return await SimTools.channel.invokeMethod<bool>(action, {
              'number': phone,
              if (action == 'compose') 'body': text,
            }) ==
            true;
      }

      final opened = msg == null
          ? await open(body)
          : await core.openPendingSms(peer, msg, body, open);
      if (!mounted) return;
      if (!opened) {
        issue = msg == null ? 'noSimApp' : 'simChanged';
        return;
      }
      widget.close();
      if (msg != null) toast(t('simPaused'));
    } on PlatformException {
      issue = action == 'pickPhone' ? 'simPickError' : 'noSimApp';
    } catch (_) {
      issue = action == 'pickPhone' ? 'simPickError' : 'saveFailed';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final calling = widget.callReason != null;
    final pending = widget.pending;
    final c = context.rc;
    final title = t(
      calling
          ? 'simCallOffer'
          : menu
          ? 'simTools'
          : 'simPending',
    );
    return RSheet(
      label: title,
      onDismiss: () {
        if (!busy) widget.close();
      },
      children: [
        RSheetTitle(title),
        if (calling) RSheetText(t(widget.callReason!)),
        RLabel('${widget.contact.name} · ${t('simNumber')}'),
        const SizedBox(height: 8),
        RField(
          controller: number,
          onChanged: (_) {
            if (auto) setState(() => auto = false);
          },
          enabled: !busy,
          keyboardType: TextInputType.phone,
          hint: '+40…',
          label: t('simNumber'),
          maxLength: 64,
        ),
        const SizedBox(height: 8),
        RBtn(
          text: t('simPick'),
          sm: true,
          kind: RBtnKind.ghost,
          onTap: busy ? null : () => act('pickPhone'),
        ),
        if (!menu) ...[
          const SizedBox(height: 8),
          RHint(t('simOnce')),
          const SizedBox(height: 12),
        ],
        if (menu) const SizedBox(height: 12),
        if (menu) RSheetText(t('simHint')),
        if (supportsAuto) ...[
          RRow(
            children: [
              Expanded(child: RLabel(t('smsAuto'))),
              RSwitch(
                label: t('smsAuto'),
                value: auto,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        auto = v;
                        issue = null;
                      }),
              ),
            ],
          ),
          if (auto) RHint(t('smsAutoHint'), color: c.warn),
          const SizedBox(height: 12),
        ],
        if (calling) RSheetText(t('simCallHint')),
        if (widget.draft.isNotEmpty && !calling)
          RCard(
            pad: true,
            children: [
              RLabel(t('simPreview')),
              Text(widget.draft, style: rs(context, RipploText.body)),
              if (segments != null) RHint(t('simSegments', {'n': segments})),
            ],
          ),
        if (pending != null) ...[
          RHint(t('simWarning'), color: c.warn),
          const SizedBox(height: 8),
          RHint(t('simPendingHint')),
          const SizedBox(height: 16),
        ],
        if (issue != null) ...[
          RHint(t(issue!), color: c.danger),
          const SizedBox(height: 8),
        ],
        ...gapped(
          [
            if (menu)
              RBtn(text: t('save'), onTap: busy ? null : () => act('save')),
            if (menu || calling)
              RBtn(
                text: t('simDial'),
                icon: LucideIcons.phone,
                kind: menu ? RBtnKind.ghost : RBtnKind.primary,
                onTap: busy ? null : () => act('dial'),
              ),
            if (!calling)
              RBtn(
                text: t(
                  pending != null
                      ? pending.retryPaused
                            ? 'simPending'
                            : 'simPauseSms'
                      : widget.draft.isEmpty
                      ? 'simSms'
                      : 'simDraft',
                ),
                kind: menu ? RBtnKind.ghost : RBtnKind.primary,
                onTap: busy ? null : () => act('compose'),
              ),
            RBtn(
              text: t('cancel'),
              kind: RBtnKind.ghost,
              onTap: busy ? null : widget.close,
            ),
          ],
          8,
          vertical: true,
        ),
      ],
    );
  }
}
