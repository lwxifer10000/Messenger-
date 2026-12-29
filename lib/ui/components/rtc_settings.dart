import 'package:material_ui/material_ui.dart';

import '../../simplex/rtc.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

/// Inline consent for contacts that previously opted out of direct calls.
/// This never creates, replaces or shares a SimpleX invitation.
class RtcSettings extends StatefulWidget {
  const RtcSettings({super.key, required this.options, this.enable});
  final RtcOptions? options;
  final Future<void> Function()? enable;
  @override
  State<RtcSettings> createState() => _RtcSettingsState();
}

class _RtcSettingsState extends State<RtcSettings> {
  bool busy = false;
  bool failed = false;

  Future<void> allow() async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await widget.enable?.call();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RHint(t(widget.options?.direct == true ? 'directCallShort' : 'rtcOff')),
      if (widget.options?.direct == true || widget.enable != null)
        RHint(t('directCallExplain')),
      if (widget.enable != null && widget.options == null)
        RBtn(block: true, text: t('rtcEnableDirect'), onTap: busy ? null : allow),
      if (failed) RHint(t('netFailed')),
    ],
  );
}
