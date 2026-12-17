import '../util/js_compat.dart';

final _lines = <String>[];
final _control = RegExp(r'[\x00-\x1f\x7f]');

// Keep diagnostics in process. Sending them to USB is an explicit action
// in Settings, never a side effect of receiving a nearby device's packet.
void diagLog(String m) {
  final safe = cut(m, 0, 512).replaceAll(_control, ' ');
  final stamp = DateTime.fromMillisecondsSinceEpoch(now(), isUtc: true)
      .toIso8601String()
      .substring(11, 23);
  _lines.add('$stamp $safe');
  if (_lines.length > 400) _lines.removeAt(0);
}

String diagText() => _lines.join('\n');

void diagClear() => _lines.clear();
