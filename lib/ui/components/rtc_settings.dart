import 'package:flutter/services.dart' show Clipboard;
import 'package:share_plus/share_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../../simplex/rtc.dart';
import '../../core/messenger_core.dart' show SimplexCalls;
import '../ui_request_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

Future<void> showRtcSettings(
  BuildContext context,
  SimplexCalls rtc,
  String id,
) async {
  final hidden = ui.hideTabs;
  ui.hideTabs = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => ListenableBuilder(
        listenable: rtc.connectionState,
        builder: (context, _) => RtcSettings(
          options: rtc.options(id),
          rtc: rtc,
          peer: id,
          networkRevision: () => rtc.networkRevision,
          remember: (revision) => rtc.rememberRelay(id, revision),
        ),
      ),
    );
  } finally {
    ui.hideTabs = hidden;
  }
}

class RtcSettings extends StatefulWidget {
  const RtcSettings({
    super.key,
    required this.options,
    this.rtc,
    this.peer,
    this.networkRevision,
    this.remember,
  });
  final RtcOptions? options;
  final SimplexCalls? rtc;
  final String? peer;
  final int Function()? networkRevision;
  final ValueChanged<int>? remember;
  @override
  State<RtcSettings> createState() => _RtcSettingsState();
}

class _RtcSettingsState extends State<RtcSettings> {
  bool busy = false;
  bool? verified;
  String? notice;

  Future<void> run(Future<void> Function() task, String done) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
      notice = done;
    } catch (_) {
      notice = 'inviteFailed';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<Widget> recovery(SimplexCalls rtc, String id) {
    final config = rtc.options(id);
    return [
      RSheetText(t(rtc.connectionHint(id))),
      if (config == null && rtc.canEnable(id)) ...[
        RSheetText(t('directCallExplain')),
        RBtn(
          block: true,
          text: t('rtcEnableDirect'),
          onTap: busy ? null : () => run(() => rtc.enableDirect(id), 'directCallShort'),
        ),
      ],
      if (!rtc.available(id))
        RBtn(
          block: true,
          text: t('rtcRepair'),
          onTap: busy ? null : () {
            rtc.repair(id);
            setState(() => notice = rtc.connectionHint(id));
          },
        ),
      if (rtc.needsPairing(id)) ...[
        RSheetText(t('rtcPrivateHelp')),
        RBtn(
          block: true,
          text: t('rtcShare'),
          onTap: busy ? null : () => run(() async {
            final link = await rtc.invitation(id);
            if (!mounted) return;
            final result = await SharePlus.instance.share(ShareParams(text: link));
            if (result.status == ShareResultStatus.unavailable) {
              throw StateError('share');
            }
          }, 'rtcPairing'),
        ),
        RBtn(
          block: true,
          text: t('rtcPaste'),
          onTap: busy ? null : () => run(() async {
            final data = await Clipboard.getData(Clipboard.kTextPlain);
            if (!mounted) return;
            await rtc.acceptInvitation(id, data?.text ?? '');
          }, 'rtcPairing'),
        ),
      ],
      if (notice != null && notice != rtc.connectionHint(id) && !rtc.available(id))
        RSheetText(t(notice!)),
    ];
  }

  Future<void> check() async {
    final config = widget.options;
    if (busy || config == null) return;
    final revision = widget.networkRevision?.call();
    setState(() {
      busy = true;
      verified = null;
    });
    final ok = await AndroidRtcLink.checkRelay(config);
    if (!mounted) return;
    final same = revision == widget.networkRevision?.call();
    if (ok && same && revision != null) widget.remember?.call(revision);
    setState(() {
      busy = false;
      verified = ok && same;
    });
  }

  @override
  Widget build(BuildContext context) => RSheet(
    label: t('rtcTitle'),
    onDismiss: () => Navigator.pop(context),
    children: [
      RSheetTitle(t('rtcTitle')),
      RSheetText(
        t(
          widget.options == null
              ? 'rtcOff'
              : widget.options!.direct
              ? 'directCallShort'
              : 'rtcEnabled',
        ),
      ),
      if (widget.rtc != null && widget.peer != null)
        ...recovery(widget.rtc!, widget.peer!),
      if (widget.options?.direct == true)
        RSheetText(t('directCallExplain'))
      else if (widget.options != null)
        RSheetText(t('rtcPrivacyHint')),
      if (widget.options?.relayOnly == true)
        RBtn(
          block: true,
          text: t(busy ? 'rtcChecking' : 'rtcCheck'),
          onTap: busy ? null : check,
        ),
      if (verified != null)
        RSheetText(t(verified! ? 'rtcVerified' : 'rtcUnverified')),
      RBtn(
        text: t('close'),
        block: true,
        kind: RBtnKind.ghost,
        onTap: () => Navigator.pop(context),
      ),
    ],
  );
}
