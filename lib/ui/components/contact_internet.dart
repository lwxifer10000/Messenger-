import 'package:material_ui/material_ui.dart';
import '../../mesh/internet_routes.dart';
import '../../mesh/mqtt_relay.dart';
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

/// Editing a form never initiates traffic. Only Apply saves an endpoint.
class ContactInternet extends StatefulWidget {
  const ContactInternet({
    super.key,
    required this.status,
    this.path = InternetPath.unknown,
    this.radioOnly = false,
    required this.endpoints,
    required this.apply,
    this.callsEnabled = false,
    this.callsReady = false,
    this.onCallsChanged,
    this.smpEnabled = false,
    this.smpPaired = false,
    this.smpConnecting = false,
    this.smpOffline = false,
    this.smpFailed = false,
    this.onSmpChanged,
    this.onReconnect,
    this.allowAutomatic = false,
    this.bestRelay,
    this.smpCount = 0,
    this.onRtc,
    this.rtcEnabled = false,
    this.relayOnly = false,
  });
  final RelayStatus status;
  final InternetPath path;
  final bool radioOnly;
  final List<String> endpoints;
  final Future<void> Function(List<String>) apply;
  final bool callsEnabled, callsReady, allowAutomatic;
  final int smpCount;
  final VoidCallback? onRtc;
  final bool rtcEnabled, relayOnly;
  final String? bestRelay;
  final bool smpEnabled, smpPaired, smpConnecting, smpOffline, smpFailed;
  final Future<void> Function(bool)? onSmpChanged;
  final VoidCallback? onReconnect;
  final Future<void> Function(bool)? onCallsChanged;
  @override
  State<ContactInternet> createState() => _ContactInternetState();
}

class _ContactInternetState extends State<ContactInternet> {
  final primary = TextEditingController(), backup = TextEditingController();
  bool editing = false, busy = false, showMqtt = false, automatic = false;
  String? error;
  @override
  void dispose() {
    primary.dispose();
    backup.dispose();
    super.dispose();
  }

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

  void edit() {
    primary.text = widget.endpoints.firstOrNull ?? '';
    backup.text = widget.endpoints.length > 1 ? widget.endpoints[1] : '';
    setState(() {
      editing = true;
      automatic = publicMqttPool(widget.endpoints);
      showMqtt = widget.endpoints.isNotEmpty;
      error = null;
    });
  }

  Future<void> save({bool disable = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final endpoints = disable
          ? <String>[]
          : automatic
          ? [...publicMqttRelays]
          : [
              RelayAddress.parse(primary.text).toString(),
              if (backup.text.trim().isNotEmpty)
                RelayAddress.parse(backup.text).toString(),
            ];
      if (endpoints.length != endpoints.toSet().length) {
        throw const FormatException();
      }
      await widget.apply(endpoints);
      if (mounted) setState(() => editing = false);
    } on FormatException {
      if (mounted) setState(() => error = 'netInvalid');
    } catch (_) {
      if (mounted) setState(() => error = 'netFailed');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final active = widget.status != RelayStatus.off;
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
    final tint = switch (widget.status) {
      RelayStatus.online => c.ok,
      RelayStatus.retry => c.warn,
      _ => c.text2,
    };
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
                    color: active || enabled ? c.accent : c.text2,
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
                        if (active || !enabled)
                          RHint(
                            active && widget.radioOnly
                                ? t('netRadioOnly')
                                : '${active && smp ? "MQTT · " : ""}${t("net_${widget.status.name}")}',
                            color: tint,
                          ),
                        if ((active || enabled) &&
                            !widget.radioOnly &&
                            path != null)
                          RHint(t('routeCurrent', {'path': path})),
                      ],
                    ),
                  ),
                ], 12),
              ),
              if (!editing) ...[
                if (active &&
                    widget.bestRelay != null &&
                    widget.endpoints.length > 1)
                  RHint(
                    t('mqttBest', {'addr': widget.bestRelay!}),
                    color: c.ok,
                  ),
                if (active)
                  for (final addr in widget.endpoints)
                    RMono(addr, color: c.text2),
                if (active && !widget.radioOnly) RHint(t('netHandover')),
                if (!active && !enabled) RHint(t('netSummary')),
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
                if (active && widget.onCallsChanged != null) ...[
                  REntry(
                    LucideIcons.phone,
                    t(enabled && widget.onRtc != null ? 'rtcMqtt' : 'netCalls'),
                    subtitle: RHint(
                      t(
                        !widget.callsEnabled
                            ? 'netCallsOff'
                            : widget.callsReady
                            ? 'netCallsReady'
                            : 'netCallsWaiting',
                      ),
                      color: widget.callsReady ? c.ok : c.text2,
                    ),
                    trailing: RSwitch(
                      value: widget.callsEnabled,
                      label: t(
                        enabled && widget.onRtc != null
                            ? 'rtcMqtt'
                            : 'netCalls',
                      ),
                      onChanged: busy
                          ? null
                          : (value) => _toggle(value, widget.onCallsChanged),
                    ),
                  ),
                  RHint(t('netCallsHint')),
                ],
                RBtn(
                  block: true,
                  kind: RBtnKind.ghost,
                  text: t('netEdit'),
                  onTap: busy ? null : edit,
                ),
                if (active)
                  RBtn(
                    block: true,
                    kind: RBtnKind.danger,
                    text: t(smp ? 'mqttStop' : 'netStop'),
                    onTap: busy ? null : () => save(disable: true),
                  ),
              ] else ...[
                if (smp) ...[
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
                  REntry(
                    LucideIcons.wifi,
                    'MQTT',
                    subtitle: RHint(
                      active
                          ? widget.endpoints.join(' · ')
                          : 'test.mosquitto.org · TLS',
                    ),
                    onTap: busy
                        ? null
                        : () => setState(() => showMqtt = !showMqtt),
                    trailing: RotatedBox(
                      quarterTurns: showMqtt ? 3 : 1,
                      child: Lucide(
                        LucideIcons.chevronRight,
                        size: 18,
                        color: c.text2,
                      ),
                    ),
                  ),
                ],
                if (!smp || showMqtt) ...[
                  if (widget.allowAutomatic)
                    REntry(
                      LucideIcons.refreshCw,
                      t('mqttAuto'),
                      subtitle: RHint(t('mqttAutoHint')),
                      trailing: RSwitch(
                        value: automatic,
                        label: t('mqttAuto'),
                        onChanged: busy
                            ? null
                            : (v) => setState(() => automatic = v),
                      ),
                    ),
                  if (automatic) ...[
                    for (final addr in publicMqttRelays)
                      RMono(addr, color: c.text2),
                    RHint(t('mqttPublic')),
                  ] else ...[
                    RHint(t('netGuide')),
                    RLabel(t('netPrimary')),
                    RField(
                      controller: primary,
                      enabled: !busy,
                      hint: 'relay.example.org:8883',
                      maxLength: 259,
                      keyboardType: TextInputType.url,
                    ),
                    RLabel(t('netSecondary')),
                    RField(
                      controller: backup,
                      enabled: !busy,
                      hint: 'relay2.example.org:8883',
                      maxLength: 259,
                      keyboardType: TextInputType.url,
                    ),
                    RHint(t('netPrivacy')),
                    RBtn(
                      block: true,
                      sm: true,
                      kind: RBtnKind.ghost,
                      text: t('netDemo'),
                      onTap: busy
                          ? null
                          : () {
                              primary.text = 'test.mosquitto.org:8886';
                            },
                    ),
                    RHint(t('netDemoHint')),
                  ],
                  RBtn(
                    block: true,
                    text: t(
                      active
                          ? 'save'
                          : smp || automatic
                          ? 'mqttEnable'
                          : 'netEnable',
                    ),
                    onTap: busy ? null : save,
                  ),
                ],
                RBtn(
                  block: true,
                  text: t(smp ? 'close' : 'cancel'),
                  kind: RBtnKind.ghost,
                  onTap: busy
                      ? null
                      : () => setState(() {
                          editing = false;
                          error = null;
                        }),
                ),
              ],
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
