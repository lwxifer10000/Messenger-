import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Only the application operator supplies this public URL. Provider secrets
/// never enter the APK or the encrypted per-contact settings.
const turnBroker = String.fromEnvironment('MESSENGER_TURN_BROKER');

class ManagedTurn {
  ManagedTurn(this.endpoint, {Future<Map> Function(Uri)? request})
    : _request = request ?? _post;
  final String endpoint;
  final Future<Map> Function(Uri) _request;
  Future<Map<String, Object>>? _pending;
  Timer? _expiry;

  static bool validEndpoint(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.contains('.') &&
        uri.userInfo.isEmpty &&
        uri.port == 443 &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.path == '/v1/turn';
  }

  /// Coalesce control and video negotiation. The short cache is scoped
  /// to one peer. A failed request never permanently disables calling.
  Future<Map<String, Object>> resolve() =>
      _pending ??= Future.microtask(_load);
  Future<Map<String, Object>> _load() async {
    try {
      if (!validEndpoint(endpoint)) throw const FormatException('TURN service');
      final data = await _request(Uri.parse(endpoint))
          .timeout(const Duration(seconds: 6));
      final user = data['username'], password = data['credential'];
      bool valid(Object? value) =>
          value is String &&
          value.length <= 256 &&
          RegExp(r'^[!-~]+$').hasMatch(value);
      if (!valid(user) || !valid(password) || data['ttl'] != 14400) {
        throw const FormatException('TURN lease');
      }
      _expiry = Timer(const Duration(minutes: 2), clear);
      return Map<String, Object>.unmodifiable({
        'server': 'turn.cloudflare.com:443',
        'user': user as String,
        'password': password as String,
        'relayOnly': true,
      });
    } catch (_) {
      clear();
      throw StateError('TURN unavailable');
    }
  }

  void clear() {
    _expiry?.cancel();
    _pending = null;
  }

  static Future<Map> _post(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    final deadline = Timer(
      const Duration(seconds: 6),
      () => client.close(force: true),
    );
    try {
      final req = await client.postUrl(uri);
      req.followRedirects = false;
      req.contentLength = 0;
      final response = await req.close();
      if (response.statusCode != 200 ||
          response.headers.contentType?.mimeType != 'application/json') {
        throw const FormatException('TURN service');
      }
      final bytes = <int>[];
      await for (final block in response) {
        if (bytes.length + block.length > 2048) {
          throw const FormatException('TURN response');
        }
        bytes.addAll(block);
      }
      return jsonDecode(utf8.decode(bytes)) as Map;
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }
}
