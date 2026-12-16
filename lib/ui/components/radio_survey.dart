import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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

  @override
  Widget build(BuildContext context) {
    final data = info;
    if (data == null) {
      return const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw)));
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final connected = data.state == 'connected';
    final nodes = connected ? data.nodes : const <bridge.RadioNode>[];
    final matches = nodes
        .where((n) => n.id.contains(query) && (!recent || n.isRecent(now)))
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
          RSection('${t("nodeDirectory")} · ${nodes.length}'),
          if (nodes.isEmpty) RSheetText(t('noHeard')),
          if (nodes.isNotEmpty) ...[
            RSeg<bool>(
              options: [(false, t('alertsAll')), (true, t('recentTwoHours'))],
              value: recent,
              onChanged: (v) => setState(() {
                recent = v;
                limit = 12;
              }),
            ),
            RField(
              search: true,
              hint: t('nodeFilter'),
              label: t('nodeFilter'),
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
                  Expanded(child: Text(n.id, style: monoStyle(context))),
                  Text(
                    n.timestampLabel(now) ?? t('unknownTime'),
                    style: rs(context, RipploText.sub, context.rc.text2),
                  ),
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
