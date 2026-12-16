import 'package:material_ui/material_ui.dart';
import '../../mesh/internet_routes.dart';
import '../../mesh/mqtt_relay.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

String? routeName(Object? code) => switch (code) {
  'mobile' => t('routeMobile'),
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
  });
  final RelayStatus status;
  final InternetPath path;
  final bool radioOnly;
  final List<String> endpoints;
  final Future<void> Function(List<String>) apply;
  final bool callsEnabled, callsReady;
  final Future<void> Function(bool)? onCallsChanged;
  @override
  State<ContactInternet> createState() => _ContactInternetState();
}

class _ContactInternetState extends State<ContactInternet> {
  final primary = TextEditingController(), backup = TextEditingController();
  bool editing = false, busy = false;
  String? error;
  @override
  void dispose() {
    primary.dispose();
    backup.dispose();
    super.dispose();
  }

  Future<void> _toggleCalls(bool value) async {
    if (busy || widget.onCallsChanged == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onCallsChanged!(value);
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
                    color: active ? c.accent : c.text2,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RLabel(t('netTitle')),
                        RHint(
                          active && widget.radioOnly
                              ? t('netRadioOnly')
                              : t('net_${widget.status.name}'),
                          color: tint,
                        ),
                        if (active && !widget.radioOnly && path != null)
                          RHint(t('routeCurrent', {'path': path})),
                      ],
                    ),
                  ),
                ], 12),
              ),
              if (!editing) ...[
                if (active)
                  for (final addr in widget.endpoints)
                    RMono(addr, color: c.text2),
                if (active && !widget.radioOnly) RHint(t('netHandover')),
                if (!active) RHint(t('netSummary')),
                if (active && widget.onCallsChanged != null) ...[
                  REntry(
                    LucideIcons.phone,
                    t('netCalls'),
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
                      label: t('netCalls'),
                      onChanged: busy ? null : _toggleCalls,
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
                    text: t('netStop'),
                    onTap: busy ? null : () => save(disable: true),
                  ),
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
                RBtn(
                  block: true,
                  text: t(active ? 'save' : 'netEnable'),
                  onTap: busy ? null : save,
                ),
                RBtn(
                  block: true,
                  text: t('cancel'),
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
