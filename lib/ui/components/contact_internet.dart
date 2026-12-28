import 'package:material_ui/material_ui.dart';
import '../../mesh/internet_routes.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

String? routeName(Object? code) => switch (code) {
  'iroh' => 'Iroh · QUIC',
  'mqttRelay' => t('encryptedRelay'),
  'p2p' => 'P2P · WebRTC',
  'xftp' => 'SimpleX XFTP',
  'p2pWifi' => 'P2P · Wi-Fi',
  'p2pMobile' => 'P2P · ${t("routeMobile")}',
  'meshtastic' => 'LoRa · Meshtastic',
  'mobile' => t('routeMobile'),
  'smp' => 'SimpleX',
  'session' => 'Session',
  'briar' => 'Briar',
  'nostr' => 'Nostr Private Relay',
  'onion' => 'Tor Onion P2P',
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
    this.chatAllowed = false,
    this.chatRestricted = false,
    this.onChatChanged,
  });
  final InternetPath path;
  final bool radioOnly;
  final int smpCount;
  final VoidCallback? onRtc;
  final bool rtcEnabled, relayOnly, chatAllowed, chatRestricted;
  final Future<void> Function(bool)? onChatChanged;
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
      children: [
        REntry(
          LucideIcons.shieldCheck,
          t('smpRelays'),
          iconColor: enabled ? c.actionText : c.text2,
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (enabled)
                RHint(
                  [
                    if (!widget.radioOnly &&
                        !widget.smpOffline &&
                        !widget.smpFailed &&
                        !widget.smpConnecting &&
                        widget.smpPaired &&
                        widget.smpCount > 1)
                      t('smpRouteCount', {'n': widget.smpCount})
                    else
                      t(smpStatus),
                    if (!widget.radioOnly && !widget.smpOffline && path != null)
                      t('routeCurrent', {'path': path}),
                  ].join(' · '),
                  color: widget.smpFailed ? c.warn : c.text2,
                ),
              if (!enabled || !widget.smpPaired) RHint(t('smpGuide')),
            ],
          ),
          trailing: RSwitch(
            value: enabled,
            label: t('smpRelays'),
            onChanged: busy ? null : (v) => _toggle(v, widget.onSmpChanged),
          ),
        ),
        if (enabled &&
            !widget.radioOnly &&
            !widget.smpOffline &&
            widget.smpFailed &&
            widget.onReconnect != null)
          REntry(
            LucideIcons.refreshCw,
            t('mobileReconnect'),
            onTap: widget.onReconnect,
          ),
        if (enabled && widget.smpPaired && widget.onChatChanged != null)
          REntry(
            LucideIcons.messageCircle,
            t('directChat'),
            subtitle: RHint(
              t(widget.chatRestricted ? 'directChatBlocked' : 'directChatHint'),
            ),
            trailing: RSwitch(
              value: !widget.chatRestricted && widget.chatAllowed,
              label: t('directChat'),
              onChanged: busy || widget.chatRestricted
                  ? null
                  : (v) => _toggle(v, widget.onChatChanged),
            ),
          ),
        if (enabled && widget.onRtc != null)
          REntry(
            LucideIcons.phone,
            t('rtcTitle'),
            subtitle: !widget.smpPaired
                ? RHint(t('rtcRepair'))
                : !widget.rtcEnabled
                ? RHint(t('rtcOff'))
                : widget.relayOnly
                ? RHint(t('rtcTurn'), color: c.ok)
                : RHint(t('directCallShort')),
            iconColor: widget.rtcEnabled ? c.ok : null,
            opens: true,
            onTap: widget.onRtc,
          ),
        if (error != null) RHint(t(error!), color: c.danger),
      ],
    );
  }
}
