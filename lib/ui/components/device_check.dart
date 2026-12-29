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
