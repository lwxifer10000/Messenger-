import 'package:material_ui/material_ui.dart';
import '../../mesh/internet_routes.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

String? routeName(Object? code) => switch (code) {
  'mobile' => t('routeMobile'),
  'smp' => 'SimpleX',
  'wifi' => t('routeWifi'),
  'vpn' => t('routeVpn'),
  'bluetooth' => t('routeBluetooth'),
  'localWifi' => t('routeLocalWifi'),
  'radio' => t('routeRadio'),
  _ => null,
};

class ContactInternet extends StatefulWidget {
  const ContactInternet({
    super.key,
    this.path = InternetPath.unknown,
    this.radioOnly = false,
    this.smpEnabled = false,
    this.smpPaired = false,
    this.smpConnecting = false,
    this.smpOffline = false,
    this.smpFailed = false,
    this.onSmpChanged,
    this.onReconnect,
    this.smpCount = 0,
    this.onRtc,
    this.rtcEnabled = false,
    this.relayOnly = false,
  });
  final InternetPath path;
  final bool radioOnly;
  final int smpCount;
  final VoidCallback? onRtc;
  final bool rtcEnabled, relayOnly;
  final bool smpEnabled, smpPaired, smpConnecting, smpOffline, smpFailed;
  final Future<void> Function(bool)? onSmpChanged;
  final VoidCallback? onReconnect;
  @override
  State<ContactInternet> createState() => _ContactInternetState();
}

class _ContactInternetState extends State<ContactInternet> {
  bool busy = false;
  String? error;
  Future<void> _toggle(bool value, Future<void> Function(bool)? change) async {
    if (busy || change == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await change(value);
    } catch (_) {
      if (mounted) setState(() => error = 'netFailed');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final path = routeName(widget.path.name);
    final smp = widget.onSmpChanged != null;
    final enabled = smp && widget.smpEnabled;
    final smpStatus = widget.radioOnly
        ? 'netRadioOnly'
        : widget.smpOffline
        ? 'net_offline'
        : widget.smpFailed
        ? 'net_retry'
        : widget.smpConnecting
        ? 'net_switching'
        : widget.smpPaired
        ? 'mobileReady'
        : 'mobilePairing';
    if (!smp) return const SizedBox.shrink();
    return RCard(
      pad: true,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(
            [
              Row(
                children: gapped([
                  RIconFrame(
                    LucideIcons.wifi,
                    color: enabled ? c.accent : c.text2,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RLabel(t('netTitle')),
                        if (enabled)
                          RHint(
                            !widget.radioOnly &&
                                    !widget.smpOffline &&
                                    !widget.smpFailed &&
                                    !widget.smpConnecting &&
                                    widget.smpCount > 1
                                ? t('smpRouteCount', {'n': widget.smpCount})
                                : 'SimpleX · ${t(smpStatus)}',
                          ),
                        if (!enabled) RHint(t('net_off')),
                        if (enabled && !widget.radioOnly && path != null)
                          RHint(t('routeCurrent', {'path': path})),
                      ],
                    ),
                  ),
                ], 12),
              ),
              if (enabled &&
                  !widget.radioOnly &&
                  !widget.smpOffline &&
                  !widget.smpConnecting &&
                  widget.onReconnect != null)
                REntry(
                  LucideIcons.refreshCw,
                  t('mobileReconnect'),
                  onTap: widget.onReconnect,
                ),
              if (enabled && widget.onRtc != null)
                REntry(
                  LucideIcons.phone,
                  t('rtcTitle'),
                  subtitle: RHint(
                    !widget.rtcEnabled
                        ? t('rtcOff')
                        : widget.relayOnly
                        ? t('rtcTurn')
                        : t('rtcEnabled'),
                    color: widget.rtcEnabled ? c.ok : c.text2,
                  ),
                  onTap: widget.onRtc,
                ),
              REntry(
                LucideIcons.shieldCheck,
                t('smpRelays'),
                subtitle: RHint(t('smpGuide')),
                trailing: RSwitch(
                  value: enabled,
                  label: t('smpRelays'),
                  onChanged: busy
                      ? null
                      : (v) => _toggle(v, widget.onSmpChanged),
                ),
              ),
              if (error != null) RHint(t(error!), color: c.danger),
            ],
            10,
            vertical: true,
          ),
        ),
      ],
    );
  }
}
