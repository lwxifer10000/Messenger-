import 'package:material_ui/material_ui.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

class DeviceCheck extends StatefulWidget {
  const DeviceCheck({super.key, required this.network, required this.device});
  final Future<String> Function() network;
  final Future<Map<String, Object?>> Function({required bool media}) device;

  @override
  State<DeviceCheck> createState() => _DeviceCheckState();
}

class _DeviceCheckState extends State<DeviceCheck> {
  String? busy;
  String? network, media;
  String tr(String ro, String en) => locale.value == 'ro' ? ro : en;

  String bytes(Object? n) {
    if (n is! int || n < 0) return '—';
    if (n < 1024) return '$n B';
    if (n < 1048576) return '${(n / 1024).toStringAsFixed(1)} KiB';
    return '${(n / 1048576).toStringAsFixed(2)} MiB';
  }

  String sensor(Object? status) => switch (status) {
    'permission' => tr('Lipsește permisiunea', 'Permission required'),
    'quiet' => tr('Semnal prea slab', 'Too quiet'),
    'signal' => tr('Sunet detectat', 'Sound detected'),
    'opened' => tr('Camera s-a deschis', 'Camera opened'),
    'tone' => tr('Ton pornit. Confirmă că îl auzi.', 'Tone started. Check that you hear it.'),
    'skipped' => tr('Test întrerupt', 'Interrupted'),
    _ => t('diagUnavailable'),
  };

  Future<void> check(bool sensors) async {
    if (busy != null) return;
    setState(() {
      busy = sensors ? 'media' : 'net';
      if (sensors) {
        media = null;
      } else {
        network = null;
      }
    });
    try {
      if (sensors) {
        final data = await widget.device(media: true);
        media = [
          "${tr('Microfon', 'Microphone')} · ${sensor(data['mic'])}",
          "${tr('Cameră', 'Camera')} · ${sensor(data['camera'])}",
          "${tr('Ieșire audio', 'Audio output')} · ${sensor(data['output'])}",
        ].join('\n');
      } else {
        final summary = await widget.network();
        if (!mounted) return;
        Map<String, Object?> data = {};
        try {
          data = await widget.device(media: false);
        } catch (_) {
          // Usage counters are optional and do not determine reachability.
        }
        String usage(String key) =>
            "${bytes(data[key])} · ${tr('fundal', 'background')} ${bytes(data['${key}Bg'])}";
        network = [
          summary,
          if (data['pssBytes'] is int)
            "${tr('Memorie proces', 'Process memory')} (PSS) · ${bytes(data['pssBytes'])}",
          if (data['lowMemory'] == true)
            tr('Android raportează memorie disponibilă redusă.', 'Android reports low system memory.'),
          tr('Trafic Messenger estimat în ultimele 24 h', 'Estimated Messenger traffic over 24 h'),
          "Wi-Fi · ${usage('wifi')}",
          "${t('d209Mobile')} · ${usage('mobile')}",
          tr('— indică date indisponibile.', '— means data unavailable.'),
        ].join('\n');
      }
    } catch (_) {
      if (sensors) {
        media = t('diagUnavailable');
      } else {
        network = t('diagUnavailable');
      }
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) => RCard(children: [
    REntry(LucideIcons.radioTower, tr('Test de conexiune și trafic', 'Connectivity and data usage'),
      subtitle: RHint(busy == 'net' ? t('d209Running') : network ??
        tr('Verifică Tor și SimpleX. Pentru confirmarea de la destinatar, folosește monitorul conversației.',
           'Check Tor and SimpleX. Use the chat monitor for peer confirmation.')),
      onTap: busy == null ? () => check(false) : null),
    REntry(LucideIcons.pulse, tr('Test audio și video', 'Audio and video check'),
      subtitle: RHint(busy == 'media' ? tr('Vorbește acum…', 'Speak now…') : [
        tr('La atingere, vorbește. Testul deschide camera și redă un ton scurt pe ieșirea activă. Nu salvează înregistrări.',
           'Tap and speak. The test opens the camera and plays a brief tone on the active output. No recordings are saved.'),
        ?media,
      ].join('\n')),
      onTap: busy == null ? () => check(true) : null),
  ]);
}

/// Explicit snapshots only. Keeping this screen open does not start a timer.
class UsageCard extends StatefulWidget {
  const UsageCard({super.key, required this.read});
  final Future<Map<String, Object?>> Function(bool reset) read;

  @override
  State<UsageCard> createState() => _UsageCardState();
}

class _UsageCardState extends State<UsageCard> {
  Map<String, Object?>? sample;
  bool busy = false, failed = false;

  String tr(String ro, String en) => locale.value == 'ro' ? ro : en;

  Future<void> read(bool reset) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final result = await widget.read(reset);
      if (result['seconds'] is! int) throw const FormatException();
      if (mounted) sample = result;
    } catch (_) {
      if (mounted) failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String describe(Map<String, Object?> data) {
    final seconds = data['seconds'] as int;
    final elapsed = '${seconds ~/ 3600} h ${seconds ~/ 60 % 60} min ${seconds % 60} s';
    String bytes(Object? value) {
      if (value is! int || value < 0) return '—';
      if (value < 1024) return '$value B';
      if (value < 1048576) return '${(value / 1024).toStringAsFixed(1)} KiB';
      return '${(value / 1048576).toStringAsFixed(2)} MiB';
    }

    String window(String title, Map values) {
      final low = values['min'], high = values['max'];
      final samples = values['samples'];
      return [
        title,
        "Wi-Fi · ${bytes(values['wifi'])}",
        "${t('d209Mobile')} · ${bytes(values['mobile'])}",
        if (low is int && high is int && samples is int)
          tr('Baterie observată · $low–$high% în $samples intervale',
              'Observed battery · $low–$high% across $samples intervals'),
      ].join('\n');
    }

    final initial = data['initial'];
    final level = data['level'];
    final battery = level is! int
        ? '—'
        : initial is int
        ? '$initial% → $level%'
        : '$level%';
    return [
      if (data['fresh'] == true)
        tr('Interval nou. Atinge din nou pentru actualizare.',
            'New interval. Tap again to refresh.'),
      'Messenger · $elapsed',
      "${tr('Primit', 'Received')} ${bytes(data['rx'])} · ${tr('Trimis', 'Sent')} ${bytes(data['tx'])}",
      if (data['cpuMs'] case final int ms)
        "${tr('Timp CPU în proces', 'Process CPU time')} · ${(ms / 1000).toStringAsFixed(2)} s",
      "${tr('Bateria telefonului', 'Phone battery')} · $battery",
      if (data['charging'] == true) tr('Se încarcă', 'Charging'),
      if (data['saver'] == true) tr('Economisire activă', 'Battery saver on'),
      tr('Nivelul bateriei reflectă consumul întregului telefon.',
          'Battery levels reflect the whole phone.'),
      if (data['day'] case final Map day)
        window(tr('Ultimele 24 de ore', 'Last 24 hours'), day),
      if (data['week'] case final Map week)
        window(tr('Ultimele 7 zile', 'Last 7 days'), week),
      if (data['week'] is Map)
        tr('Trafic Messenger estimat de Android. Niveluri grupate la 30 min, doar când aplicația le observă. — indică date indisponibile.',
            'Messenger data estimated by Android. Battery levels grouped in 30-minute intervals when observed. — means unavailable.'),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) => RCard(children: [
    REntry(LucideIcons.batteryCharging, tr('Baterie și trafic', 'Battery and data'),
      subtitle: RHint(busy ? t('d209Running') : failed ? t('diagUnavailable') :
        sample == null
            ? tr('Atinge pentru a citi contoarele locale. Fără monitorizare în fundal.',
                'Tap to read local counters. No background monitoring.')
            : describe(sample!)),
      onTap: busy ? null : () => read(false)),
    if (sample != null)
      REntry(LucideIcons.refreshCw, tr('Începe alt interval', 'Start new interval'),
        onTap: busy ? null : () => read(true)),
  ]);
}
