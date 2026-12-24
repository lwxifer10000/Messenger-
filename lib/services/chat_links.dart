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
  bool get supportsVideoPreview =>
      provider == 'youtube' || provider == 'tiktok';
  String get title {
    if (provider == 'instagram') return 'Instagram';
    if (provider == 'facebook') return 'Facebook';
    if (provider == 'youtube') return 'YouTube';
    if (provider == 'tiktok') return 'TikTok';
    final last = uri.pathSegments.where((x) => x.isNotEmpty).lastOrNull;
    return last == null ? host : _plain(last.replaceAll(RegExp('[-_]+'), ' '));
  }

  static final _finder = RegExp(
    r'''(?:https?://|www\.|(?:m\.|vm\.|vt\.)?(?:youtu\.be|youtube\.com|tiktok\.com|instagram\.com|facebook\.com)/)[^\s<>"'«»“”]+''',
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
      if (const {'www.instagram.com', 'instagram.com'}.contains(h)) {
        final reel = RegExp(
          r'^/reel/([A-Za-z0-9_-]{5,32})/?$',
        ).firstMatch(uri.path);
        if (reel != null) {
          return ChatLink(uri, provider: 'instagram', id: reel[1]);
        }
      }
      if (const {
        'www.facebook.com',
        'm.facebook.com',
        'facebook.com',
      }.contains(h)) {
        final video = RegExp(
          r'^/(?:reel|(?:[A-Za-z0-9._-]+/)?videos)/([0-9]{5,24})/?$',
        ).firstMatch(uri.path);
        final fbId =
            video?[1] ??
            (const {'/watch', '/watch/', '/video.php'}.contains(uri.path)
                ? uri.queryParameters['v']
                : null);
        if (fbId != null && RegExp(r'^[0-9]{5,24}$').hasMatch(fbId)) {
          return ChatLink(uri, provider: 'facebook', id: fbId);
        }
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
  // Signed poster URLs often exceed the 200-character display text limit.
  Uri? url;
  for (final tag in [
    'og:image:secure_url',
    'og:image',
    'og:image:url',
    'twitter:image',
    'twitter:image:src',
  ]) {
    final raw = meta(tag).trim();
    if (raw.isEmpty || raw.length > 4096) continue;
    try {
      final candidate = base.resolve(raw);
      if (candidate.scheme == 'https' &&
          webAddress(candidate) &&
          candidate.toString().length <= 4096) {
        url = candidate;
        break;
      }
    } on FormatException {
      continue;
    }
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

ChatLink? tikTokPageLink(String page) {
  final doc = html.parse(page);
  for (final raw in [
    doc.querySelector('link[rel="canonical"]')?.attributes['href'],
    doc.querySelector('meta[property="og:url"]')?.attributes['content'],
  ]) {
    if (raw == null) continue;
    final video = ChatLink.parse(raw);
    if (video != null && video.provider == 'tiktok' && video.id != null) {
      return video;
    }
  }
  return null;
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
    bool metadata = false,
    String? provider,
  }) async {
    for (var hop = 0; hop < 5; hop++) {
      if (!webAddress(url) ||
          url.scheme != 'https' ||
          url.toString().length > 4096 ||
          (provider != null && !videoHost(provider, url.host, picture)) ||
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
        picture
            ? 'image/jpeg,image/png,image/webp'
            : metadata
            ? 'application/json'
            : 'text/html',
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
              : metadata
              ? type != 'application/json'
              : !const {'text/html', 'application/xhtml+xml'}.contains(type))) {
        throw const FormatException();
      }
      final data = BytesBuilder(copy: false);
      final limit = picture ? 2 * 1024 * 1024 : 128 * 1024;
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
    return tikTokPageLink(utf8.decode(bytes, allowMalformed: true))?.id;
  }

  // Automatic requests are reconstructed from the video identifier. Strip
  // referral parameters and never follow a redirect to an arbitrary host.
  Future<VideoDetails> videoPreview(ChatLink link) async {
    final provider = link.provider;
    if (!link.supportsVideoPreview || provider == null) {
      throw const FormatException();
    }
    var video = link;
    if (video.id == null) {
      final clean = Uri.https(link.uri.host, link.uri.path);
      final (uri, page) = await _fetch(clean, short: true, provider: provider);
      final resolved = ChatLink.parse(uri.toString());
      if (resolved?.id == null) {
        video = tikTokPageLink(utf8.decode(page, allowMalformed: true)) ?? link;
      } else {
        video = resolved!;
      }
    }
    final id = video.id;
    if (id == null || provider != video.provider) throw const FormatException();
    final youtube = provider == 'youtube';
    final remote = videoCanonical(video);
    final endpoint = Uri.https(remote.host, '/oembed', {
      'url': remote.toString(),
      if (youtube) 'format': 'json',
    });
    String title = '', author = '';
    Uri? cover = youtube
        ? Uri.https('i.ytimg.com', '/vi/$id/hqdefault.jpg')
        : null;
    try {
      final (_, raw) = await _fetch(
        endpoint,
        metadata: true,
        provider: provider,
      ).timeout(const Duration(seconds: 3));
      final data = jsonDecode(utf8.decode(raw)) as Map;
      title = _plain(data['title'] is String ? data['title'] : '');
      author = _plain(data['author_name'] is String ? data['author_name'] : '');
      final image = data['thumbnail_url'];
      if (image is String && image.length <= 4096) {
        final uri = Uri.tryParse(image);
        if (uri != null &&
            uri.scheme == 'https' &&
            videoHost(provider, uri.host, true)) {
          cover = uri;
        }
      }
    } catch (_) {
      // A YouTube poster can be loaded independently of oEmbed.
    }
    // An oEmbed response can outlive its signed CDN URL. On failure use
    // one alternate poster under the same host policy and overall timeout.
    Future<VideoDetails> poster(Uri uri) async {
      final (_, bytes) = await _fetch(uri, picture: true, provider: provider);
      if (bytes.isEmpty) throw const FormatException('empty poster');
      return ((title: title, description: author, image: null), bytes);
    }

    try {
      if (cover != null) {
        try {
          return await poster(cover);
        } on Exception {
          // Try the provider's alternate image below.
        }
      }
      if (youtube) {
        return await poster(Uri.https('i.ytimg.com', '/vi/$id/mqdefault.jpg'));
      }
      final (base, page) = await _fetch(remote, provider: provider);
      final metadata = await compute(parseLinkDetails, (
        utf8.decode(page, allowMalformed: true),
        base,
      ));
      if (title.isEmpty) title = metadata.title;
      final alternative = metadata.image;
      if (alternative == null || alternative == cover) {
        throw const FormatException('poster unavailable');
      }
      return await poster(alternative);
    } on Exception {
      if (title.isEmpty && author.isEmpty) rethrow;
      return ((title: title, description: author, image: null), null);
    }
  }

  Future<(LinkDetails, Uint8List?)> preview(ChatLink link) async {
    final provider = link.video ? link.provider : null;
    final target = switch (provider) {
      'instagram' => Uri.https('www.instagram.com', '/reel/${link.id}/'),
      'facebook' => Uri.https('www.facebook.com', '/watch/', {'v': link.id!}),
      _ => link.uri.replace(scheme: 'https'),
    };
    final (base, data) = await _fetch(target, provider: provider);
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
        bytes = (await _fetch(cover, picture: true, provider: provider)).$2;
      } catch (_) {}
    }
    if (details.title.isEmpty && details.description.isEmpty && bytes == null) {
      throw const FormatException();
    }
    return (details, bytes);
  }
}

typedef VideoDetails = (LinkDetails, Uint8List?);

bool videoHost(String provider, String host, bool picture) {
  if (provider == 'youtube') {
    return picture
        ? host == 'i.ytimg.com' || host == 'img.youtube.com'
        : host == 'www.youtube.com';
  }
  if (provider == 'instagram' || provider == 'facebook') {
    final domain = provider == 'instagram' ? 'instagram.com' : 'facebook.com';
    if (host == domain ||
        host == 'www.$domain' ||
        (provider == 'facebook' && host == 'm.facebook.com')) {
      return true;
    }
    return picture &&
        (host.endsWith('.fbcdn.net') ||
            (provider == 'instagram' && host.endsWith('.cdninstagram.com')));
  }
  if (provider != 'tiktok') return false;
  if (!picture) return tikHost(host);
  return const [
    'tiktokcdn.com',
    'tiktokcdn-us.com',
    'tiktokcdn-eu.com',
    'tiktok.com',
  ].any((domain) => host == domain || host.endsWith('.$domain'));
}

Uri videoCanonical(ChatLink video) {
  final id = video.id;
  if (id == null) throw const FormatException();
  if (video.provider == 'youtube') {
    return Uri.https('www.youtube.com', '/watch', {'v': id});
  }
  if (video.provider != 'tiktok') throw const FormatException();
  final handle = video.uri.pathSegments.firstOrNull;
  final user =
      handle != null && RegExp(r'^@[a-zA-Z0-9._]{1,48}$').hasMatch(handle)
      ? handle
      : '@_';
  return Uri.https('www.tiktok.com', '/$user/video/$id');
}

// A short memory-only cache avoids re-contacting either provider on every
// scroll. It stores artwork and titles, never message text or tracking URLs.
class VideoPreviewPool {
  VideoPreviewPool(this.loader);
  final Future<VideoDetails> Function(ChatLink link) loader;
  final _active =
      <
        String,
        ({Future<VideoDetails> result, List<bool Function()> listeners})
      >{};
  final _cache = <String, (DateTime, VideoDetails)>{};
  final _queue = <Completer<void>>[];
  int _running = 0;
  static final shared = VideoPreviewPool((link) async {
    final reader = LinkReader();
    try {
      return await reader
          .videoPreview(link)
          .timeout(const Duration(seconds: 10));
    } finally {
      reader.close();
    }
  });

  String _key(ChatLink link) =>
      '${link.provider}/${link.id ?? link.uri.host + link.uri.path}';

  void discard(ChatLink link) => _cache.remove(_key(link));

  Future<VideoDetails> load(ChatLink link, {bool Function()? canStart}) {
    final key = _key(link);
    final cached = _cache.remove(key);
    if (cached != null && cached.$1.isAfter(DateTime.now())) {
      _cache[key] = cached;
      return Future.value(cached.$2);
    }
    final check = canStart ?? () => true;
    final pending = _active[key];
    if (pending != null) {
      pending.listeners.add(check);
      return pending.result;
    }
    // Register the shared request before invoking even a synchronous loader.
    final listeners = [check];
    final result = Future<VideoDetails>.microtask(
      () => _fetch(link, key, listeners),
    );
    _active[key] = (result: result, listeners: listeners);
    return result;
  }

  Future<VideoDetails> _fetch(
    ChatLink link,
    String key,
    List<bool Function()> listeners,
  ) async {
    if (_running >= 2) {
      final gate = Completer<void>();
      _queue.add(gate);
      await gate.future;
    } else {
      _running++;
    }
    try {
      // A queued request may outlive its chat or the permission to preview.
      if (!listeners.any((check) => check())) {
        throw StateError('preview cancelled');
      }
      final result = await loader(link);
      if (result.$2 == null) return result;
      _cache[key] = (DateTime.now().add(const Duration(minutes: 10)), result);
      while (_cache.length > 10 ||
          _cache.values.fold<int>(0, (n, v) => n + (v.$2.$2?.length ?? 0)) >
              4 * 1024 * 1024) {
        _cache.remove(_cache.keys.first);
      }
      return result;
    } finally {
      _active.remove(key);
      if (_queue.isNotEmpty) {
        _queue.removeAt(0).complete();
      } else {
        _running--;
      }
    }
  }
}
