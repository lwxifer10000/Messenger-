import 'package:material_ui/material_ui.dart';
import '../../core/messenger_core.dart' show CallAccess, SimplexCallStatus;
import '../../translations.dart';
import '../shared_widgets.dart';

class CallRoutes extends StatelessWidget {
  const CallRoutes({
    super.key,
    required this.access,
    required this.configure,
    required this.profile,
    required this.reconnect,
    required this.call,
    required this.close,
    required this.reason,
    this.video = false,
  });

  final CallAccess? access;
  final VoidCallback configure, profile, reconnect, close;
  final VoidCallback? call;
  final String reason;
  final bool video;

  @override
  Widget build(BuildContext context) {
    final routes = access;
    final simplex = routes?.simplex;
    final ready = routes?.ready == true;
    final failed = reason != 'err_call_no_link';
    return RSheet(
      onDismiss: close,
      label: t('netCalls'),
      children: [
        RSheetTitle(t('netCalls')),
        if (failed) RSheetText(t(reason)),
        if (routes == null)
          RSheetText(t('err_call_no_link'))
        else ...[
          if (!ready) RSheetText(t('callSetupHint')),
          RCard(
            children: [
              if (simplex == SimplexCallStatus.unsupported)
                RSheetText(t('err_call_unsupported'))
              else
                REntry(
                  LucideIcons.phone,
                  t('rtcTitle'),
                  opens: true,
                  onTap: simplex == SimplexCallStatus.unpaired
                      ? profile
                      : configure,
                  subtitle: RHint(
                    t(switch (simplex!) {
                      SimplexCallStatus.unpaired => 'mobilePairing',
                      SimplexCallStatus.disabled => 'rtcOff',
                      SimplexCallStatus.validating => 'callValidating',
                      SimplexCallStatus.connecting => 'net_switching',
                      SimplexCallStatus.failed => 'net_retry',
                      SimplexCallStatus.ready => 'rtcEnabled',
                      SimplexCallStatus.unsupported => 'err_call_unsupported',
                    }),
                  ),
                ),
              if (simplex == SimplexCallStatus.failed)
                REntry(
                  LucideIcons.refreshCw,
                  t('mobileReconnect'),
                  onTap: reconnect,
                ),
            ],
          ),
          if (ready)
            RBtn(
              text: t(video ? 'videoCall' : 'callAction'),
              block: true,
              onTap: call,
            ),
        ],
        RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: close),
      ],
    );
  }
}
