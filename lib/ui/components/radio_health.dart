import 'package:material_ui/material_ui.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

String radioIssue(String code) {
  final key = 'loraErr_$code';
  final value = t(key);
  return value == key ? code : value;
}

class RadioHealthView extends StatefulWidget {
  const RadioHealthView(this.mesh, this.retry, this.initial, {super.key});
  final Mesh mesh;
  final Future<bool> Function(String) retry;
  final LoraStatus initial;

  @override
  State<RadioHealthView> createState() => _RadioHealthState();
}

class _RadioHealthState extends State<RadioHealthView> {
  late LoraStatus status;
  late Unsub cancel;
  bool pending = false;
  bool rejected = false;

  @override
  void initState() {
    super.initState();
    status = widget.initial;
    cancel = widget.mesh.on('lora', (data) {
      if (!mounted) return;
      setState(() {
        status = LoraStatus.fromJson(data);
        rejected = false;
      });
    });
    _refresh();
  }

  Future<void> _refresh() async {
    final before = status;
    final next = await widget.mesh.loraStatus();
    if (mounted && identical(before, status)) setState(() => status = next);
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }

  Future<void> _retry() async {
    if (pending || status.state != 'waiting') return;
    final ticket = status.health.ticket;
    if (ticket.isEmpty) return;
    setState(() => pending = true);
    final accepted = await widget.retry(ticket);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    setState(() {
      pending = false;
      rejected = !accepted && status.health.ticket == ticket;
    });
  }

  String _stamp(int value, {bool clockOnly = false}) {
    final date = DateTime.fromMillisecondsSinceEpoch(value);
    String two(int v) => v.toString().padLeft(2, '0');
    final clock = '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
    return clockOnly ? clock : '${two(date.day)}.${two(date.month)}  $clock';
  }

  @override
  Widget build(BuildContext context) {
    final data = status.health;
    final waiting = status.state == 'waiting';
    final online = status.state == 'connected';
    final title = t(switch (status.state) {
      'connected' => 'loraConnected',
      'waiting' => 'radioWaiting',
      'scanning' => 'loraSearching',
      'connecting' => 'loraConnecting',
      _ => 'loraOff',
    });
    Widget metric(String key, String value, {bool inset = true}) => Padding(
      padding: EdgeInsets.symmetric(vertical: 11, horizontal: inset ? 16 : 0),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        runSpacing: 4,
        children: [
          Text(t(key), style: rs(context, RipploText.body, context.rc.text2)),
          RLabel(value),
        ],
      ),
    );
    final issue = data.lastIssue.isEmpty ? status.error : data.lastIssue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        RCard(
          children: [
            RRow(
              children: [
                RIconFrame(LucideIcons.waves),
                Expanded(
                  child: RLabel(
                    title,
                    color: online ? context.rc.accent : null,
                  ),
                ),
              ],
            ),
            if (online && data.onlineSince > 0)
              metric('radioOnlineSince', _stamp(data.onlineSince)),
            metric('radioDrops', '${data.drops}'),
            if (!online) metric('radioStreak', '${data.failures}'),
          ],
        ),
        if (issue.isNotEmpty) ...[
          const SizedBox(height: 12),
          metric(
            'radioLastIssue',
            data.issueAt > 0 ? _stamp(data.issueAt) : '',
            inset: false,
          ),
          RSheetText(radioIssue(issue)),
        ],
        if (waiting) ...[
          const SizedBox(height: 20),
          if (data.retryAt > 0)
            RLabel(
              t('radioRetryAt', {
                'time': _stamp(data.retryAt, clockOnly: true),
              }),
            ),
          const SizedBox(height: 12),
          if (data.ticket.isNotEmpty)
            RBtn(
              icon: LucideIcons.refreshCw,
              text: t('radioTryNow'),
              onTap: pending ? null : _retry,
            ),
          if (rejected) RSheetText(t('radioTryChanged')),
          const SizedBox(height: 12),
          RSheetText(t('radioCool')),
        ],
        const SizedBox(height: 16),
      ],
    );
  }
}
