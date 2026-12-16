import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import '../../mesh/native_mesh_bridge.dart' as bridge;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

class RadioSurvey extends StatefulWidget {
  const RadioSurvey(this.mesh, {super.key});
  final bridge.Mesh mesh;
  @override
  State<RadioSurvey> createState() => _SurveyState();
}

class _SurveyState extends State<RadioSurvey> {
  bridge.LoraInfo? info;
  bool busy = false;
  String query = '';
  int limit = 12;
  bool recent = false;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final value = await widget.mesh.loraInfo();
      if (mounted) setState(() => info = value);
    } catch (_) {
      if (mounted) setState(() => info = bridge.LoraInfo.empty);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget details(MeshNode n, {String? time}) {
    final values = [
      ?time,
      if (n.rssi != null) 'RSSI ${n.rssi} dBm',
      if (n.snr != null) 'SNR ${n.snr!.toStringAsFixed(1)} dB',
      if (n.hops != null) '${t("radioHopsAway")} ${n.hops}',
    ];
    final power = [
      if (n.battery != null)
        n.battery == 101 ? t('radioPower') : '${n.battery}%',
      if (n.voltage != null) '${n.voltage!.toStringAsFixed(2)} V',
      if (n.utilization != null)
        '${t("radioUtil")} ${n.utilization!.toStringAsFixed(1)}%',
      if (n.airTx != null) '${t("radioAir")} ${n.airTx!.toStringAsFixed(2)}%',
    ];
    final sub = rs(context, RipploText.sub, context.rc.text2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(n.label, style: rs(context, RipploText.body)),
        if (values.isNotEmpty) Text(values.join(' · '), style: sub),
        if (power.isNotEmpty) Text(power.join(' · '), style: sub),
        if (values.isEmpty && power.isEmpty)
          Text(t('radioNoSignal'), style: sub),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = info;
    if (data == null) {
      return const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw)));
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final connected = data.state == 'connected';
    final nodes = connected ? data.nodes : const <bridge.RadioNode>[];
    final radio = data.radio;
    MeshNode? node(bridge.RadioNode n) =>
        radio?.nodes[int.tryParse(n.id.substring(1), radix: 16)];
    final filter = t(radio == null ? 'nodeFilter' : 'radioSearch');
    final matches = nodes
        .where(
          (n) =>
              (node(n)?.label ?? n.id).toLowerCase().contains(query) &&
              (!recent || n.isRecent(now)),
        )
        .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RRow(
          children: [
            Expanded(child: RLabel(t(connected ? 'loraConnected' : 'loraOff'))),
            RIconBtn(
              icon: LucideIcons.refreshCw,
              label: t('refresh'),
              spin: busy,
              onTap: busy ? null : _refresh,
            ),
          ],
        ),
        if (connected) ...[
          RSheetText(t('devLoraCounters', {'tx': data.tx, 'rx': data.rx})),
          if (data.radioHops != null)
            RSheetText('${t("stationHops")} · ${data.radioHops}'),
          if (radio != null && radio.self > 0) ...[
            const SizedBox(height: 12),
            RSection(t('radioSelf')),
            const SizedBox(height: 4),
            details(radio.nodes[radio.self] ?? MeshNode(radio.self, const {})),
          ],
          if (radio != null) const SizedBox(height: 12),
          RSection('${t("nodeDirectory")} · ${nodes.length}'),
          if (nodes.isEmpty) RSheetText(t('noHeard')),
          if (nodes.isNotEmpty) ...[
            if (radio != null) const SizedBox(height: 6),
            RSeg<bool>(
              options: [(false, t('alertsAll')), (true, t('recentTwoHours'))],
              value: recent,
              onChanged: (v) => setState(() {
                recent = v;
                limit = 12;
              }),
            ),
            if (radio != null) const SizedBox(height: 6),
            RField(
              search: true,
              hint: filter,
              label: filter,
              onChanged: (v) => setState(() {
                query = v.toLowerCase().trim();
                limit = 12;
              }),
            ),
            if (matches.isEmpty) RSheetText(t('noHeard')),
            for (final n in matches.take(limit))
              RListRow(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: n.id));
                  if (mounted) toast(t('nodeCopied'));
                },
                children: [
                  Lucide(
                    LucideIcons.waves,
                    size: 19,
                    color: n.isRecent(now) ? context.rc.ok : context.rc.text2,
                  ),
                  if (node(n) case final detail?)
                    Expanded(
                      child: details(
                        detail,
                        time: n.timestampLabel(now) ?? t('unknownTime'),
                      ),
                    )
                  else ...[
                    Expanded(child: Text(n.id, style: monoStyle(context))),
                    Text(
                      n.timestampLabel(now) ?? t('unknownTime'),
                      style: rs(context, RipploText.sub, context.rc.text2),
                    ),
                  ],
                ],
              ),
            if (matches.length > limit)
              RBtn(
                text: t('moreNodes'),
                kind: RBtnKind.ghost,
                onTap: () => setState(() => limit += 12),
              ),
          ],
        ],
      ],
    );
  }
}
