import 'package:material_ui/material_ui.dart';
import '../../core/messenger_core.dart'
    show CallAccess, SimplexCallStatus, MqttCallStatus;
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
    this.retryMqtt,
    required this.sim,
    required this.close,
    required this.reason,
  });

  final CallAccess? access;
  final VoidCallback configure, profile, reconnect, sim, close;
  final VoidCallback? call, retryMqtt;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final routes = access;
    final simplex = routes?.simplex;
    final mqtt = routes?.mqtt;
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
              if (simplex != SimplexCallStatus.unsupported)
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
                      SimplexCallStatus.failed => 'mobileReconnect',
                      SimplexCallStatus.ready => 'rtcEnabled',
                      SimplexCallStatus.unsupported => 'err_call_unsupported',
                    }),
                  ),
                ),
              REntry(
                LucideIcons.wifi,
                t('rtcMqtt'),
                opens: true,
                onTap: profile,
                subtitle: RHint(
                  t(switch (mqtt!) {
                    MqttCallStatus.unconfigured => 'netEdit',
                    MqttCallStatus.disabled => 'callMqttOff',
                    MqttCallStatus.waiting => 'callMqttWaiting',
                    MqttCallStatus.ready => 'netCallsReady',
                  }),
                ),
              ),
              if (simplex == SimplexCallStatus.failed ||
                  simplex == SimplexCallStatus.connecting ||
                  (failed && simplex == SimplexCallStatus.ready))
                REntry(
                  LucideIcons.refreshCw,
                  t('mobileReconnect'),
                  onTap: reconnect,
                ),
            ],
          ),
          if (retryMqtt != null && mqtt == MqttCallStatus.ready)
            RBtn(text: t('callRetryMqtt'), block: true, onTap: retryMqtt)
          else if (ready)
            RBtn(text: t('callAction'), block: true, onTap: call),
        ],
        RBtn(text: t('callChooseSim'), kind: RBtnKind.ghost, onTap: sim),
        RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: close),
      ],
    );
  }
}
