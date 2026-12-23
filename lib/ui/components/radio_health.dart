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
  const RadioHealthView(
    this.mesh,
    this.retry,
    this.initial, {
    super.key,
    this.pause,
  });
  final Mesh mesh;
  final Future<bool> Function(String) retry;
  final Future<bool> Function(String)? pause;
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
    try {
      final next = await widget.mesh.loraStatus();
      if (mounted && identical(before, status)) setState(() => status = next);
    } catch (_) {
      if (mounted && identical(before, status)) setState(() => rejected = true);
    }
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }

  Future<void> _act(Future<bool> Function(String) action) async {
    if (pending || status.state != 'waiting') return;
    final ticket = status.health.ticket;
    if (ticket.isEmpty) return;
    setState(() {
      pending = true;
      rejected = false;
    });
    var accepted = false;
    try {
      accepted = await action(ticket);
    } catch (_) {
      accepted = false;
    }
    if (!mounted) return;
    if (status.health.ticket == ticket) await _refresh();
    if (!mounted) return;
    setState(() {
      pending = false;
      rejected = rejected || (!accepted && status.health.ticket == ticket);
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
    final paused = waiting && data.paused;
    final bluetooth = const [
      'bluetooth_off',
      'ble_permission',
    ].contains(data.lastIssue);
    final title = t(switch (status.state) {
      'connected' => 'loraConnected',
      'waiting' => 'radioWaiting',
      'scanning' => 'loraSearching',
      'connecting' => 'loraConnecting',
      _ => 'loraOff',
    });
    Widget metric(String key, String value) => RRow(
      children: [
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                t(key),
                style: rs(context, RipploText.body, context.rc.text2),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: kChipPadX,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: context.rc.surface2,
                  borderRadius: BorderRadius.circular(kRadiusPill),
                ),
                child: Text(value, style: rs(context, RipploText.rowLabel)),
              ),
            ],
          ),
        ),
      ],
    );
    final issue = data.lastIssue.isEmpty ? status.error : data.lastIssue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        RCard(
          children: [
            REntry(
              paused ? LucideIcons.pause : LucideIcons.waves,
              title,
              iconColor: online ? context.rc.ok : null,
            ),
            if (online && data.onlineSince > 0)
              metric('radioOnlineSince', _stamp(data.onlineSince)),
            if (data.searchProfile.isNotEmpty && (online || waiting))
              metric('radioProfile', t('radioProfile_${data.searchProfile}')),
            metric('radioDrops', '${data.drops}'),
            if (data.searchProfile.isNotEmpty && data.drops > 0)
              metric('radioRestored', '${data.reconnects}'),
            if (!online) metric('radioStreak', '${data.failures}'),
          ],
        ),
        if (issue.isNotEmpty) ...[
          const SizedBox(height: 12),
          RCard(
            borderColor: context.rc.warn.withValues(alpha: .32),
            children: [
              REntry(
                LucideIcons.circleAlert,
                t('radioLastIssue'),
                iconColor: context.rc.warn,
                subtitle: RHint(
                  [
                    radioIssue(issue),
                    if (data.issueAt > 0) _stamp(data.issueAt),
                  ].join('\n'),
                ),
              ),
            ],
          ),
        ],
        if (waiting) ...[
          const SizedBox(height: 12),
          if (data.retryAt > 0)
            RLabel(
              t(paused ? 'radioPausedUntil' : 'radioRetryAt', {
                'time': _stamp(data.retryAt, clockOnly: true),
              }),
            ),
          const SizedBox(height: 12),
          if (data.ticket.isNotEmpty)
            RBtn(
              icon: paused ? LucideIcons.play : LucideIcons.refreshCw,
              text: t(paused ? 'radioResume' : 'radioTryNow'),
              onTap: pending ? null : () => _act(widget.retry),
            ),
          if (!paused &&
              data.ticket.isNotEmpty &&
              widget.pause != null &&
              data.searchProfile.isNotEmpty) ...[
            const SizedBox(height: 8),
            RBtn(
              kind: RBtnKind.ghost,
              icon: LucideIcons.pause,
              text: t('radioPause'),
              onTap: pending ? null : () => _act(widget.pause!),
            ),
          ],
          if (rejected) ...[
            const SizedBox(height: 10),
            RSheetText(t('radioTryChanged')),
          ],
          const SizedBox(height: 12),
          RSheetText(
            t(
              paused
                  ? 'radioPauseHint'
                  : bluetooth && data.searchProfile.isNotEmpty
                  ? 'radioBluetoothHint'
                  : 'radioCool',
            ),
          ),
        ],
      ],
    );
  }
}
