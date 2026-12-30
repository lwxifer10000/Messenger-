import '../util/js_compat.dart';

final _lines = <String>[];
final _control = RegExp(r'[\x00-\x1f\x7f]');

// Keep diagnostics in process. Sending them to USB is an explicit action
// in Settings, never a side effect of receiving a nearby device's packet.
void diagLog(String m) {
  final safe = privateDiagnostic(cut(m, 0, 512).replaceAll(_control, ' '));
  final stamp = DateTime.fromMillisecondsSinceEpoch(
    now(),
    isUtc: true,
  ).toIso8601String().substring(11, 23);
  _lines.add('$stamp $safe');
  if (_lines.length > 400) _lines.removeAt(0);
}

String diagText() => _lines.join('\n');

void diagClear() => _lines.clear();

// Apply again when exporting logs received from older clients.
String privateDiagnostic(String text) => text
    .replaceAll(RegExp(r'/(?:data|storage|sdcard|mnt|cache)/[^\r\n]+', caseSensitive: false), '[path]')
    .replaceAll(RegExp(r'\bBearer\s+[^\s]+', caseSensitive: false), '[credential]')
    .replaceAll(RegExp(r'\b(?:smp|xftp|socks5?|content|file|ripplo|messenger):\S+', caseSensitive: false), '[url]')
    .replaceAll(RegExp(r'\b[\w.+-]+@[\w.-]+\.[a-z]{2,}\b', caseSensitive: false), '[email]')
    .replaceAll(RegExp(r'\b[a-z2-7]+\.onion\b', caseSensitive: false), '[host]')
    .replaceAll(RegExp(r'\b(?:[0-9][ -]?){29}[0-9]\b'), '[code]')
    .replaceAll(
      RegExp(r'(?:https?://|turns?:|stuns?:|simplex:)\S+', caseSensitive: false),
      '[url]',
    )
    .replaceAll(RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b'), '[ip]')
    .replaceAll(
      RegExp(r'(?:[a-fA-F0-9]{0,4}:){2,}[a-fA-F0-9:]{0,39}(?:%\w+)?'),
      '[address]',
    )
    .replaceAll(
      RegExp(r'-?\d{1,3}\.\d{4,}\s*[, ]\s*-?\d{1,3}\.\d{4,}'),
      '[gps]',
    )
    .replaceAll(
      RegExp(r'\b(?:[a-fA-F0-9]{8,}|[A-Z0-9]{16}|[A-Za-z0-9_+/=-]{28,})\b'),
      '[id]',
    )
    .replaceAll(
      RegExp(
        r'\b(?:sdp|iceCandidate|sessionId|deviceName|localId|xfFile|xfLane|xfItem|xfIntent|xfPart|xfBefore|partsV1|latitude|longitude|lat|lng|lon|callId|peerId|chatId|deviceId|access_token|refresh_token|ssid|bssid|ice-ufrag|ice-pwd|candidate|xfKey|localKey|name|node|peer|host|user|password|token|key|authorization|cookie|secret|pin|passphrase|invite|phone|address|filename)"?\s*[=:]\s*[^\r\n]+',
        caseSensitive: false,
      ),
      '[private]',
    );
