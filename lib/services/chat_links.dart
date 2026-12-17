import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:html/parser.dart' as html;

class ChatLink {
  const ChatLink(this.uri, {this.provider, this.id});
  final Uri uri;
  final String? provider, id;
  String get host => uri.host.replaceFirst(RegExp(r'^www\.'), '');
  bool get video => provider != null;
  String get title {
    if (provider == 'youtube') return 'YouTube';
    if (provider == 'tiktok') return 'TikTok';
    final last = uri.pathSegments.where((x) => x.isNotEmpty).lastOrNull;
    return last == null ? host : _plain(last.replaceAll(RegExp('[-_]+'), ' '));
  }

  static final _finder = RegExp(
    r'''(?:https?://|www\.|(?:m\.|vm\.|vt\.)?(?:youtu\.be|youtube\.com|tiktok\.com)/)[^\s<>"'«»“”]+''',
    caseSensitive: false,
  );
  static Iterable<({int start, int end, ChatLink link})> scan(
    String text,
  ) sync* {
    for (final m in _finder.allMatches(text)) {
      if (m.start > 0 && RegExp(r'[\w@./:-]').hasMatch(text[m.start - 1])) {
        continue;
      }
      var raw = m[0]!;
      if (raw.length > 2048) continue;
      raw = raw.replaceFirst(RegExp(r'[.,;:!?…\]}]+$'), '');
      final balance = '('.allMatches(raw).length - ')'.allMatches(raw).length;
      if (balance < 0 && raw.endsWith(')')) {
        final tail = RegExp(r'\)+$').firstMatch(raw)![0]!.length;
        raw = raw.substring(0, raw.length - (-balance).clamp(0, tail));
      }
      final link = parse(raw);
      if (link != null) {
        yield (start: m.start, end: m.start + raw.length, link: link);
      }
    }
  }

  static ChatLink? parse(String raw) {
    if (raw.length > 2048 ||
        RegExp(r'[\x00-\x20\\\u202a-\u202e\u2066-\u2069]').hasMatch(raw)) {
      return null;
    }
    try {
      final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
      if (uri == null || !webAddress(uri)) return null;
      final h = uri.host;
      final parts = uri.pathSegments;
      final first = parts.firstOrNull;
      String? id;
      if (h == 'youtu.be') {
        id = first;
      } else if (const {
        'www.youtube.com',
        'youtube.com',
        'm.youtube.com',
        'music.youtube.com',
        'www.youtube-nocookie.com',
      }.contains(h)) {
        if (first == 'watch') id = uri.queryParameters['v'];
        if (parts.length >= 2 &&
            const {'shorts', 'embed', 'live', 'v'}.contains(first)) {
          id = parts[1];
        }
      }
      if (id != null && RegExp(r'^[\w-]{11}$').hasMatch(id)) {
        return ChatLink(uri, provider: 'youtube', id: id);
      }
      if (tikHost(h)) {
        final match = RegExp(
          r'^/(?:@[^/]+/video/|video/|player/v1/|embed/(?:v2/)?|v/)(\d{10,24})(?:/|\.html)?$',
        ).firstMatch(uri.path);
        if (match != null) {
          return ChatLink(uri, provider: 'tiktok', id: match[1]);
        }
        if (RegExp(r'^/(?:t/)?[a-zA-Z0-9_-]{5,64}/?$').hasMatch(uri.path) &&
            (h == 'vm.tiktok.com' || h == 'vt.tiktok.com' || first == 't')) {
          return ChatLink(uri, provider: 'tiktok');
        }
      }
      return ChatLink(uri);
    } on FormatException {
      return null;
    }
  }
}

bool tikHost(String h) => const {
  'tiktok.com',
  'www.tiktok.com',
  'vm.tiktok.com',
  'vt.tiktok.com',
  'm.tiktok.com',
}.contains(h);

bool webAddress(Uri u) =>
    (u.scheme == 'https' || u.scheme == 'http') &&
    u.userInfo.isEmpty &&
    u.host.length <= 253 &&
    !u.authority.contains('@') &&
    (!u.hasPort || u.port == (u.scheme == 'https' ? 443 : 80)) &&
    RegExp(
      r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
    ).hasMatch(u.host) &&
    !const {
      'local',
      'localhost',
      'internal',
      'lan',
      'onion',
      'home',
      'arpa',
    }.contains(u.host.split('.').last);

String _plain(String value) => String.fromCharCodes(
  value
      .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .runes
      .take(200),
);

typedef LinkDetails = ({String title, String description, Uri? image});
LinkDetails parseLinkDetails((String, Uri) input) {
  final (source, base) = input;
  final doc = html.parse(source);
  String meta(String property) =>
      doc
          .querySelector('meta[property="$property"],meta[name="$property"]')
          ?.attributes['content'] ??
      '';
  String best(List<String> values) =>
      _plain(values.firstWhere((v) => v.trim().isNotEmpty, orElse: () => ''));
  final title = best([
    meta('og:title'),
    meta('twitter:title'),
    doc.querySelector('title')?.text ?? '',
  ]);
  final desc = best([meta('og:description'), meta('description')]);
  final image = best([meta('og:image'), meta('twitter:image')]);
  Uri? url;
  try {
    if (image.isNotEmpty) url = base.resolve(image);
  } on FormatException {
    url = null;
  }
  return (
    title: title,
    description: desc,
    image: url != null && webAddress(url) && url.scheme == 'https' ? url : null,
  );
}

// Resolve once per socket and pin the selected public address. TLS continues
// to validate the original hostname. Validate every redirect and cover too.
bool publicAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    return (b[0] & 0xe0) == 0x20 &&
        !(b[0] == 0x20 &&
            b[1] == 1 &&
            (b[2] < 2 || (b[2] == 13 && b[3] == 184))) &&
        !(b[0] == 0x20 && b[1] == 2);
  }
  final a = b[0], n = b[1];
  return a > 0 &&
      a < 224 &&
      a != 10 &&
      a != 127 &&
      !(a == 100 && n >= 64 && n <= 127) &&
      !(a == 169 && n == 254) &&
      !(a == 172 && n >= 16 && n <= 31) &&
      !(a == 192 && (n == 168 || n == 0 || n == 88)) &&
      !(a == 198 && (n == 18 || n == 19 || n == 51)) &&
      !(a == 203 && n == 0 && b[2] == 113);
}

class LinkReader {
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, _, _) async {
      final addresses = await InternetAddress.lookup(uri.host);
      final allowed = addresses.where(publicAddress);
      if (allowed.isEmpty) throw const FormatException('non-public');
      final address = allowed.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => allowed.first,
      );
      final task = await Socket.startConnect(address, uri.port);
      // A custom HttpClient factory owns TLS as well as TCP. Use SNI
      // and certificate validation for the original host, never its IP.
      final secure = task.socket.then((socket) async {
        try {
          return await SecureSocket.secure(socket, host: uri.host);
        } catch (_) {
          socket.destroy();
          rethrow;
        }
      });
      return ConnectionTask.fromSocket(secure, task.cancel);
    };
  void close() => _client.close(force: true);

  Future<(Uri, Uint8List)> _fetch(
    Uri url, {
    bool picture = false,
    bool short = false,
  }) async {
    for (var hop = 0; hop < 5; hop++) {
      if (!webAddress(url) ||
          url.scheme != 'https' ||
          url.toString().length > 4096 ||
          (short && !tikHost(url.host))) {
        throw const FormatException();
      }
      if (short && ChatLink.parse(url.toString())?.id != null) {
        return (url, Uint8List(0));
      }
      final req = await _client.getUrl(url);
      req.followRedirects = false;
      req.persistentConnection = false;
      req.headers.set(
        'Accept',
        picture ? 'image/jpeg,image/png,image/webp' : 'text/html',
      );
      final response = await req.close();
      if (response.isRedirect) {
        final target = response.headers.value('location');
        await response.listen((_) {}).cancel();
        if (target == null) throw const FormatException();
        url = url.resolve(target);
        continue;
      }
      final type = response.headers.contentType?.mimeType;
      if (response.statusCode != 200 ||
          (picture
              ? !const {'image/jpeg', 'image/png', 'image/webp'}.contains(type)
              : !const {'text/html', 'application/xhtml+xml'}.contains(type))) {
        throw const FormatException();
      }
      final data = BytesBuilder(copy: false);
      final limit = picture ? 768 * 1024 : 128 * 1024;
      await for (final block in response) {
        if (block.length > limit - data.length) {
          if (picture) throw const FormatException();
          data.add(block.sublist(0, limit - data.length));
          break;
        }
        data.add(block);
      }
      return (url, data.takeBytes());
    }
    throw const FormatException();
  }

  Future<String?> resolveTikTok(ChatLink link) async {
    if (link.provider != 'tiktok') return null;
    if (link.id != null) return link.id;
    final (uri, bytes) = await _fetch(
      link.uri.replace(scheme: 'https'),
      short: true,
    );
    final found = ChatLink.parse(uri.toString());
    if (found?.id != null) return found!.id;
    final doc = html.parse(utf8.decode(bytes, allowMalformed: true));
    final canonical =
        doc.querySelector('link[rel="canonical"]')?.attributes['href'] ??
        doc.querySelector('meta[property="og:url"]')?.attributes['content'];
    final result = canonical == null ? null : ChatLink.parse(canonical);
    return result?.provider == 'tiktok' ? result?.id : null;
  }

  Future<(LinkDetails, Uint8List?)> preview(ChatLink link) async {
    final (base, data) = await _fetch(link.uri.replace(scheme: 'https'));
    final details = await compute(parseLinkDetails, (
      utf8.decode(data, allowMalformed: true),
      base,
    ));
    Uint8List? bytes;
    final cover = link.provider == 'youtube'
        ? Uri.https('i.ytimg.com', '/vi/${link.id}/hqdefault.jpg')
        : details.image;
    if (cover != null) {
      try {
        bytes = (await _fetch(cover, picture: true)).$2;
      } catch (_) {}
    }
    if (details.title.isEmpty && details.description.isEmpty && bytes == null) {
      throw const FormatException();
    }
    return (details, bytes);
  }
}
