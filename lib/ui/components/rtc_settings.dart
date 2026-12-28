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
      pageBuilder: (context, _, _) => RtcSettings(
        options: rtc.options(id),
        networkRevision: () => rtc.networkRevision,
        remember: (revision) => rtc.rememberRelay(id, revision),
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
    this.networkRevision,
    this.remember,
  });
  final RtcOptions? options;
  final int Function()? networkRevision;
  final ValueChanged<int>? remember;
  @override
  State<RtcSettings> createState() => _RtcSettingsState();
}

class _RtcSettingsState extends State<RtcSettings> {
  bool busy = false;
  bool? verified;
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
