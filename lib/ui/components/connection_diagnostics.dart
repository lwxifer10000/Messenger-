import 'package:material_ui/material_ui.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import 'radio_health.dart';

typedef ConnectionRow = ({
  String name,
  String medium,
  String speed,
  num? latency,
  bool radio,
});
typedef RelayHealth = ({
  String label,
  bool error,
  bool active,
  VoidCallback? reconnect,
});

/// Uses existing observations only. Refresh never starts a scan or sends a test packet.
class ConnectionDiagnostics extends StatefulWidget {
  const ConnectionDiagnostics({
    super.key,
    required this.links,
    this.meshPeers = const [],
    required this.pending,
    required this.relay,
    required this.status,
    this.refresh,
    this.deliveryInfo,
    this.copyDelivery,
  });
  final String? deliveryInfo;
  final VoidCallback? copyDelivery;
  final List<ConnectionRow> links;
  final List<(String, int)> meshPeers;
  final int pending;
  final RelayHealth? relay;
  final LoraStatus status;
  final Future<LoraInfo> Function()? refresh;
  @override
  State<ConnectionDiagnostics> createState() => _ConnectionDiagnosticsState();
}

class _ConnectionDiagnosticsState extends State<ConnectionDiagnostics> {
  LoraInfo? info;
  bool loading = false, failed = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final load = widget.refresh;
    if (load == null || loading) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final result = await load();
      if (mounted) setState(() => info = result);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget _metric(String label, int value, Color tint, LucideData icon) =>
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Lucide(icon, color: tint, size: 18),
            const SizedBox(height: 6),
            Text(
              '$value',
              style: TextStyle(
                color: context.rc.text,
                fontWeight: FontWeight.w700,
                fontSize: 23,
                height: 1.12,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: context.rc.text2,
                height: 1.2,
              ),
            ),
          ],
        ),
      );

  Widget _row(
    LucideData icon,
    String name,
    String text,
    Color color, {
    String? value,
    Widget? action,
  }) {
    final c = context.rc;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      child: Row(
        children: [
          RIconFrame(icon, color: color),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: c.text,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    text,
                    style: TextStyle(
                      color: c.text2,
                      fontSize: 13,
                      height: 1.32,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: 8),
            Flexible(
              flex: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .11),
                  borderRadius: BorderRadius.circular(kRadiusPill),
                ),
                child: Text(
                  value,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ],
          ?action,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final relay = widget.relay;
    final header = widget.status;
    final radio = info;
    final active = radio?.state == 'connected';
    final state = switch (radio?.state) {
      'connected' => t('loraConnected'),
      'off' => t('loraOff'),
      'waiting' => t('loraConnecting'),
      _ => radio?.state ?? '',
    };
    final large = MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    return SettingsStyle(
      child: RSheet(
        label: t('diagnose'),
        onDismiss: () => Navigator.pop(context),
        children: [
          Row(
            children: [
              Expanded(child: RSheetTitle(t('diagnose'))),
              if (widget.refresh != null)
                RIconBtn(
                  icon: LucideIcons.refreshCw,
                  label: t('diagRefresh'),
                  color: loading ? c.text2 : c.accent,
                  onTap: _refresh,
                ),
              RIconBtn(
                icon: LucideIcons.x,
                label: t('close'),
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
            decoration: c.panel(featured: true),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _metric(
                  t('diagPeers'),
                  widget.links.length,
                  c.accent,
                  LucideIcons.users,
                ),
                _metric(
                  t('radioLinks'),
                  widget.links.where((l) => l.radio).length,
                  c.ok,
                  LucideIcons.radioTower,
                ),
                _metric(
                  t('diagQueue'),
                  widget.pending,
                  widget.pending > 0 ? c.warn : c.text2,
                  LucideIcons.historyClock,
                ),
              ],
            ),
          ),
          if (relay != null || widget.refresh != null) ...[
            RSection(t('diagState')),
            RCard(
              marginBottom: 0,
              children: [
                if (relay != null)
                  _row(
                    LucideIcons.wifi,
                    'SimpleX',
                    relay.label,
                    relay.error
                        ? c.warn
                        : relay.active
                        ? c.ok
                        : c.text2,
                    action: relay.reconnect == null
                        ? null
                        : RIconBtn(
                            label: t('mobileReconnect'),
                            icon: LucideIcons.refreshCw,
                            onTap: relay.reconnect,
                          ),
                  ),
                if (widget.deliveryInfo case final String info)
                  _row(
                    LucideIcons.historyClock,
                    t('diagDelivery'),
                    info,
                    c.text2,
                    action: widget.copyDelivery == null
                        ? null
                        : RIconBtn(
                            label: t('diagCopyDelivery'),
                            icon: LucideIcons.copy,
                            onTap: widget.copyDelivery!,
                          ),
                  ),
                if (failed)
                  _row(
                    LucideIcons.triangleAlert,
                    'Meshtastic',
                    t('diagRetry'),
                    c.warn,
                  )
                else if (radio != null) ...[
                  _row(
                    LucideIcons.radioTower,
                    header.radioName ?? 'Meshtastic',
                    [
                      if (header.link != null) header.link!.toUpperCase(),
                      if (large || !active) state,
                      '${t("hopLimit")} · ${header.hopLimit}',
                    ].join(' · '),
                    active ? c.ok : c.text2,
                    value: !large && active ? state : null,
                  ),
                  if (active || radio.tx + radio.rx > 0)
                    _row(
                      LucideIcons.pulse,
                      t('diagTraffic'),
                      'TX ${radio.tx}    ·    RX ${radio.rx}',
                      c.accent,
                    ),
                  _row(
                    radio.permitted
                        ? LucideIcons.shieldCheck
                        : LucideIcons.shieldAlert,
                    t('devLoraPerm'),
                    t(radio.permitted ? 'devLoraPermitted' : 'devLoraMissing'),
                    radio.permitted ? c.ok : c.warn,
                  ),
                  if (radio.error.isNotEmpty)
                    _row(
                      LucideIcons.circleAlert,
                      t('diagRetry'),
                      radioIssue(radio.error),
                      c.warn,
                    ),
                  for (final r in radio.seen)
                    _row(LucideIcons.waves, r.name, r.link, c.text2),
                ] else if (loading)
                  _row(LucideIcons.refreshCw, 'Meshtastic', '…', c.text2),
              ],
            ),
          ],
          RSection(t('diagLocal')),
          RCard(
            marginBottom: 8,
            children: [
              if (widget.links.isEmpty)
                _row(LucideIcons.users, t('nobodyNearby'), '', c.text2),
              for (final l in widget.links)
                _row(
                  l.radio
                      ? LucideIcons.waves
                      : l.medium.startsWith('BLE')
                      ? LucideIcons.bluetooth
                      : LucideIcons.wifi,
                  l.name,
                  [
                    l.medium,
                    if (l.speed.isNotEmpty) l.speed,
                    if (large && l.latency != null) '${l.latency} ms',
                  ].join(' · '),
                  l.latency != null && l.latency! > 250 ? c.warn : c.accent,
                  value: !large && l.latency != null ? '${l.latency} ms' : null,
                ),
            ],
          ),
          if (widget.meshPeers.isNotEmpty) ...[
            RSection(t('inMesh')),
            RCard(
              children: [
                for (final (name, hops) in widget.meshPeers)
                  _row(LucideIcons.radioTower, name, t('hops', {'n': hops}), c.text2),
              ],
            ),
          ],
          RHint(t('diagnoseHint')),
        ],
      ),
    );
  }
}
