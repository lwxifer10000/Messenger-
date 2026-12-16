import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

String radioDate(int value) {
  if (value <= 0 || value > 8640000000000000) return t('unknownTime');
  final d = DateTime.fromMillisecondsSinceEpoch(value);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}.${two(d.month)}.${d.year} · ${two(d.hour)}:${two(d.minute)}';
}

class RadioMetrics extends StatelessWidget {
  const RadioMetrics(this.node, {super.key});
  final MeshNode node;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final subtle = rs(context, RipploText.sub, c.text2);
    final rows = node.samples;
    Widget metric(String key, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(t(key), style: rs(context, RipploText.body, c.text2)),
          ),
          RLabel(text),
        ],
      ),
    );
    Widget graph(
      String name,
      String unit,
      List<double?> series,
      Color color,
      int digits,
    ) {
      final valid = series.nonNulls;
      if (valid.isEmpty) return const SizedBox.shrink();
      final low = valid.reduce(math.min), high = valid.reduce(math.max);
      String fmt(double v) => v.toStringAsFixed(digits);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: RLabel(name)),
                Text(
                  '${fmt(valid.last)} $unit',
                  style: rs(context, RipploText.rowLabel, color),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              label: '$name · ${fmt(low)} – ${fmt(high)} $unit',
              child: SizedBox(
                height: 62,
                child: CustomPaint(
                  painter: _Series(series, low, high, color, c.border),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text('Min ${fmt(low)}   ·   Max ${fmt(high)} $unit', style: subtle),
          ],
        ),
      );
    }

    Widget group(String key, int at, List<Widget> values) => RCard(
      pad: true,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RLabel(t(key)),
            const SizedBox(height: 3),
            Text(at == 0 ? t('atlasCached') : radioDate(at), style: subtle),
            const SizedBox(height: 6),
            ...values,
          ],
        ),
      ],
    );
    final device = <Widget>[
      if (node.battery case final v?)
        metric('atlasBattery', v == 101 ? t('radioPower') : '$v%'),
      if (node.voltage case final v?)
        metric('atlasVoltage', '${v.toStringAsFixed(2)} V'),
      if (node.utilization case final v?)
        metric('radioUtil', '${v.toStringAsFixed(1)}%'),
      if (node.airTx case final v?)
        metric('radioAir', '${v.toStringAsFixed(1)}%'),
      if (node.uptime case final v?)
        metric('atlasUptime', '${v ~/ 3600} h ${v ~/ 60 % 60} min'),
    ];
    final air = <Widget>[
      if (node.temperature case final v?)
        metric('atlasTemp', '${v.toStringAsFixed(1)} °C'),
      if (node.humidity case final v?)
        metric('atlasHumidity', '${v.toStringAsFixed(1)}%'),
      if (node.pressure case final v?)
        metric('atlasPressure', '${v.toStringAsFixed(1)} hPa'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: gapped(
        [
          RCard(
            pad: true,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RSection(t('atlasSignal')),
                  if (rows.isNotEmpty) ...[
                    graph(
                      'RSSI',
                      'dBm',
                      [for (final v in rows) v.rssi?.toDouble()],
                      c.accent,
                      0,
                    ),
                    graph('SNR', 'dB', [for (final v in rows) v.snr], c.ok, 1),
                    Text(
                      '${radioDate(rows.first.time)}  –  ${radioDate(rows.last.time)}',
                      style: subtle,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      t('atlasSeries', {'count': rows.length}),
                      style: subtle,
                    ),
                  ] else ...[
                    if (node.snr != null)
                      RLabel('SNR  ${node.snr!.toStringAsFixed(1)} dB'),
                    RSheetText(t('atlasEmpty')),
                  ],
                  if (node.hops != null)
                    metric('radioHopsAway', '${node.hops}'),
                ],
              ),
            ],
          ),
          if (device.isNotEmpty) group('atlasDevice', node.metricsAt, device),
          if (air.isNotEmpty) group('atlasAir', node.environmentAt, air),
          if (air.isEmpty && device.isEmpty) RSheetText(t('atlasNoMetrics')),
        ],
        10,
        vertical: true,
      ),
    );
  }
}

class _Series extends CustomPainter {
  _Series(this.data, this.low, this.high, this.color, this.grid);
  final List<double?> data;
  final double low, high;
  final Color color, grid;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = grid;
    for (int i = 0; i < 3; i++) {
      final y = 6 + (size.height - 12) * i / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    pen
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    Offset? prev;
    for (final (i, value) in data.indexed) {
      if (value == null) {
        prev = null;
        continue;
      }
      final x = data.length == 1
          ? size.width / 2
          : 5 + (size.width - 10) * i / (data.length - 1);
      final p = Offset(
        x,
        high == low
            ? size.height / 2
            : 6 + (size.height - 12) * (high - value) / (high - low),
      );
      if (prev != null) canvas.drawLine(prev, p, pen);
      canvas.drawCircle(p, i == data.length - 1 ? 4 : 2.3, pen);
      prev = p;
    }
  }

  @override
  bool shouldRepaint(_Series old) =>
      data != old.data || color != old.color || grid != old.grid;
}
