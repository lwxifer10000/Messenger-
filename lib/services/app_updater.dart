import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_state.dart';
import '../translations.dart';
import '../mesh/native_mesh_bridge.dart';
import '../ui/ui_request_state.dart';
import '../data/github_api_cache.dart';
import '../util/js_compat.dart' as js;

const _repository = 'lwxifer10000/Messenger-';
const projectUrl = 'https://github.com/$_repository';
const _revision = String.fromEnvironment('MESSENGER_COMMIT');
const sourceUrl = _revision == '' ? projectUrl : '$projectUrl/tree/$_revision';
const releasesUrl = 'https://api.github.com/repos/$_repository/releases';
const _raw = 'https://raw.githubusercontent.com/$_repository/downloads';
final _versionTag = RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+$');

const _fallbackVersion = String.fromEnvironment(
  'RIPPLO_VERSION',
  defaultValue: '0.0.0',
);
const _day = 24 * 3600 * 1000;
const _promptGap = 6 * 3600 * 1000;
final _sha = RegExp(r'^[0-9a-f]{64}$', caseSensitive: false);

List<int> _num(String v) => v
    .replaceFirst(RegExp(r'^v'), '')
    .split('.')
    .map(
      (n) =>
          int.tryParse(RegExp(r'^\s*[+-]?\d+').stringMatch(n)?.trim() ?? '') ??
          0,
    )
    .toList();

bool newer(String a, String b) {
  final x = _num(a), y = _num(b);
  for (var i = 0; i < 3; i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p > q;
  }
  return false;
}

String? hashOf(Map rel, String name) {
  final assets = rel['assets'] is List ? rel['assets'] as List : const [];
  for (final a in assets) {
    if (a is Map && a['name'] == name) {
      final d = a['digest'];
      if (d is String && d.startsWith('sha256:')) {
        final hash = d.substring(7);
        return _sha.hasMatch(hash) ? hash.toLowerCase() : null;
      }
      break;
    }
  }
  for (final l in '${rel['body'] ?? ''}'.split('\n')) {
    final p = l.trim().split(RegExp(r'\s+'));
    if (p.length == 2 && p[1] == name && _sha.hasMatch(p[0])) {
      return p[0].toLowerCase();
    }
  }
  return null;
}

String _assetUrl(String tag, [String suffix = '']) =>
    '$projectUrl/releases/download/$tag/Messenger-$tag$suffix.apk';
String _rawUrl(String tag, String suffix) =>
    '$_raw/${tag.substring(1)}/Messenger-$tag$suffix.apk';

String? _packageSuffix(Map release, Abi abi) {
  if (!'${release['body']}'.contains('<!-- messenger-abi -->')) return '';
  if (abi == Abi.androidArm64) return '-arm64-v8a';
  return null;
}

bool validInstall(String? url, String? sha) {
  if (url == null || sha == null || !_sha.hasMatch(sha)) return false;
  final file = RegExp(
    r'/Messenger-(v[0-9]+\.[0-9]+\.[0-9]+|dev-[0-9]+)(-arm64-v8a)?\.apk$',
  ).firstMatch(url);
  if (file == null) return false;
  final tag = file[1]!, suffix = file[2] ?? '';
  return ((suffix.isEmpty || _versionTag.hasMatch(tag)) &&
          url == _assetUrl(tag, suffix)) ||
      (_versionTag.hasMatch(tag) && url == _rawUrl(tag, suffix));
}

String? _download(Map release, String tag, String suffix) {
  final assets = release['assets'];
  if (assets is! List) return null;
  for (final asset in assets.whereType<Map>()) {
    if (asset['name'] == 'Messenger-$tag$suffix.apk') {
      return asset['browser_download_url'] == _assetUrl(tag, suffix)
          ? _assetUrl(tag, suffix)
          : null;
    }
  }
  // GitHub may publish the full APK on the downloads branch instead.
  if (!_versionTag.hasMatch(tag)) return null;
  final raw = _rawUrl(tag, suffix);
  return '${release['body']}'.contains(']($raw)') ? raw : null;
}

class PrefsGhStorage implements GhStorage {
  PrefsGhStorage(this.sp);
  final SharedPreferences sp;
  @override
  String? getItem(String key) => sp.getString(key);
  @override
  void setItem(String key, String value) => js.fire(sp.setString(key, value));
}

Future<GhResponse> httpGhFetch(String url, Map<String, String> headers) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await c.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, 'Messenger-Android-Updater');
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final h = <String, String>{};
    res.headers.forEach((k, v) => h[k.toLowerCase()] = v.join(','));
    var length = 0;
    final text = await res
        .timeout(const Duration(seconds: 30))
        .map((bytes) {
          length += bytes.length;
          if (length > 4 * 1024 * 1024) {
            throw const FormatException('GitHub response too large');
          }
          return bytes;
        })
        .transform(utf8.decoder)
        .join();
    return GhResponse(
      res.statusCode,
      headers: h,
      json: () async => jsonDecode(text),
    );
  } finally {
    c.close(force: true);
  }
}

Future<String> packageVersion() async =>
    (await PackageInfo.fromPlatform()).version;

Future<bool> packageIsDev() async {
  try {
    return (await PackageInfo.fromPlatform()).packageName.endsWith('.dev');
  } catch (_) {
    return false;
  }
}

Future<int> packageBuild() async =>
    int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;

int devBuild(String tag) =>
    int.tryParse(RegExp(r'^dev-(\d+)$').firstMatch(tag)?.group(1) ?? '') ?? -1;

class Updater {
  Updater({
    required this.mesh,
    required this.state,
    required this.ui,
    required this.getJson,
    required this.native,
    this.currentVersion = packageVersion,
    this.isDev = packageIsDev,
    this.currentBuild = packageBuild,
    this.abi = Abi.current,
    this.online = _yes,
    this.openUrl,
    this.minCheck = const Duration(milliseconds: 800),
    int Function()? now,
  }) : _now = now ?? (() => js.now());

  static bool _yes() => true;

  final Mesh mesh;
  final RipploState state;
  final UiState ui;
  final GhGet getJson;
  final bool native;
  final Future<String> Function() currentVersion;
  final Future<bool> Function() isDev;
  final Future<int> Function() currentBuild;
  final Abi Function() abi;
  final bool Function() online;
  final void Function(String url)? openUrl;
  final Duration minCheck;
  final int Function() _now;
  Future<String>? _current;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  VoidCallback? _settingsWatch;

  Future<String> version() =>
      _current ??= (native ? currentVersion() : Future.value(_fallbackVersion))
          .catchError((Object _) => _fallbackVersion)
          .then((v) => state.update.current = v);

  String _explain(Object e) {
    if (e is GhError) {
      if (e.code == 'rate') {
        final d = DateTime.fromMillisecondsSinceEpoch(e.until ?? 0);
        final hh = d.hour.toString().padLeft(2, '0');
        final mm = d.minute.toString().padLeft(2, '0');
        return t('err_rate_limit', {'time': '$hh:$mm'});
      }
      return e.message;
    }
    return '$e';
  }

  Future<void> checkUpdate([bool manual = false]) async {
    final u = state.update;
    final cur = await version();
    if (u.checking || u.installing) return;
    if (!online()) {
      if (manual) u.error = t('updateOffline');
      return;
    }
    u.checking = true;
    u.error = null;
    final t0 = _now();
    try {
      final dev = native && await isDev();
      final url = '$releasesUrl?per_page=30';
      final releases = (await getJson(url, maxAge: manual ? 0 : null) as List)
          .whereType<Map>()
          .where((r) => r['draft'] != true)
          .toList();
      // Verify the installed channel before showing a preview, even if
      // the installed version is older than GitHub's first results page.
      final installed = 'v$cur';
      final own = releases.where((r) => r['tag_name'] == installed).firstOrNull;
      var testing = own?['prerelease'] == true;
      if (!dev &&
          own == null &&
          _versionTag.hasMatch(installed) &&
          releases.any(
            (r) =>
                r['prerelease'] == true &&
                _versionTag.hasMatch('${r['tag_name']}') &&
                newer(r['tag_name'], cur),
          )) {
        try {
          final info = await getJson(
            '$releasesUrl/tags/$installed',
            maxAge: _day,
          );
          testing =
              info is Map &&
              info['tag_name'] == installed &&
              info['draft'] != true &&
              info['prerelease'] == true;
        } catch (_) {
          // Unconfirmed channel. Only stable versions are eligible.
        }
      }
      String? tag, download, hash;
      for (final r in releases) {
        final candidate = r['tag_name'];
        if (candidate is! String) continue;
        if (dev) {
          if (r['prerelease'] != true ||
              devBuild(candidate) <= devBuild(tag ?? '')) {
            continue;
          }
        } else {
          if (!_versionTag.hasMatch(candidate) ||
              (!testing && r['prerelease'] == true) ||
              (tag != null && !newer(candidate, tag))) {
            continue;
          }
        }
        final suffix = _packageSuffix(r, abi());
        if (suffix == null) continue;
        final apk = _download(r, candidate, suffix);
        final sha = hashOf(r, 'Messenger-$candidate$suffix.apk');
        if (!validInstall(apk, sha)) continue;
        tag = candidate;
        download = apk;
        hash = sha;
      }
      final release = releases.where((r) => r['tag_name'] == tag).firstOrNull;
      final assets = release?['assets'];
      final size = assets is List
          ? (assets
                .whereType<Map>()
                .where((a) => a['browser_download_url'] == download)
                .firstOrNull?['size'])
          : null;
      final notes = '${release?['body'] ?? ''}'
          .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
          .split('APK SHA-256')
          .first
          .trim();
      u['downloadSize'] = size is int && size > 0 ? size : 0;
      u['notes'] = notes.length > 700 ? '${notes.substring(0, 700)}…' : notes;
      u['verified'] = false;
      u.latest = tag?.replaceFirst(RegExp(r'^v'), '');
      u.url = tag == null ? null : '$projectUrl/releases/tag/$tag';
      u.apkUrl = download;
      u.sha256 = hash;
      u.available =
          tag != null &&
          (dev ? devBuild(tag) > await currentBuild() : newer(tag, cur));
      u.checkedAt = _now();
      if (u.available) promptUpdate(manual: manual);
    } catch (e) {
      u.error = _explain(e);
    } finally {
      final left = minCheck - Duration(milliseconds: _now() - t0);
      if (left > Duration.zero) await Future<void>.delayed(left);
      u.checking = false;
    }
  }

  void promptUpdate({bool manual = false}) {
    final u = state.update;
    if (ui.confirm != null || (!manual && _now() - u.promptedAt < _promptGap)) {
      return;
    }
    u.promptedAt = _now();
    final offered = u.apkUrl;
    final checksum = u.sha256;
    final direct = native && validInstall(u.apkUrl, u.sha256);
    ui.confirm = ConfirmRequest(
      title: t('updateFound', {'version': u.latest}),
      text: t(direct ? 'updateAsk' : 'updateAskWeb'),
      ok: t(direct ? 'updateNow' : 'openRelease'),
      cancel: t('later'),
      onOk: () async {
        if (!u.available || u.apkUrl != offered || u.sha256 != checksum) return;
        if (direct) {
          await install();
          final error = u.error;
          if (error != null) ui.toast(error);
          return;
        }
        final url = u.url;
        if (url != null && url.startsWith('https://')) openUrl?.call(url);
      },
    );
  }

  Future<void> install([bool prompt = true]) async {
    final u = state.update;
    if (u.installing) return;
    final url = u.apkUrl, sha = u.sha256;
    if (!u.available || !validInstall(url, sha)) {
      u.error = t('updateInvalid');
      return;
    }
    u.installing = true;
    u.error = null;
    u['verified'] = false;
    u.progress = 0;
    final off = mesh.on('updateProgress', (d) {
      u.progress = d['progress'] as num?;
      if (u.progress == 1) u['verified'] = true;
    });
    try {
      await mesh.installUpdate(url!, sha!, prompt);
    } catch (e) {
      final m = e is MeshError ? e.message : '$e';
      u.error = switch (m) {
        'install_permission' => t('err_install_permission'),
        'invalid_update' ||
        'hash mismatch' ||
        'wrong package' ||
        'no signature' ||
        'signature mismatch' ||
        'old_update' ||
        'too large' => t('updateInvalid'),
        'download failed' || 'update failed' => t('updateRetry'),
        'busy' => t('updateBusy'),
        'install failed -1: installer timed out' => t('updatePending230'),
        'install failed -1: cannot show installer' ||
        'install failed -1: cannot open installer' => t('updatePrompt230'),
        _ when m.startsWith('install failed 6:') || m == 'install failed 6' =>
          t('updateSpace230'),
        _ when m.startsWith('install failed 3:') || m == 'install failed 3' =>
          t('updateCancelled'),
        _ when m.startsWith('install failed') => t('updateRetry'),
        _ => m,
      };
    } finally {
      off();
      u.progress = null;
      u.installing = false;
    }
  }

  Future<void> checkIntegrity() async {
    final i = state.integrity;
    try {
      if (!native) {
        i.status = 'unsupported';
        i.checkedAt = _now();
        return;
      }
      if (!online()) {
        i.status = 'offline';
        return;
      }
      final tag = await isDev()
          ? 'dev-${await currentBuild()}'
          : 'v${await version()}';
      final rel = await getJson('$releasesUrl/tags/$tag', maxAge: _day) as Map;
      final suffix = _packageSuffix(rel, abi());
      final hash = suffix == null
          ? null
          : hashOf(rel, 'Messenger-$tag$suffix.apk');
      if (rel['tag_name'] != tag || hash == null) {
        i.status = 'unsupported';
      } else {
        final mine = await mesh.selfHash();
        i.status = mine == null || !_sha.hasMatch(mine)
            ? 'unsupported'
            : hash == mine.toLowerCase()
            ? 'ok'
            : 'mismatch';
      }
      i.checkedAt = _now();
    } catch (_) {
      i.status = 'offline';
    }
  }

  void _run() {
    if (!state.settings.autoUpdate) return;
    js.fire(checkUpdate());
    js.fire(checkIntegrity());
  }

  int _playAt = 0;

  Future<void> start() async {
    if (native && await mesh.fromPlay()) {
      state.fromPlay = true;
      state.integrity.status = 'unsupported';
      js.fire(version());
      js.fire(mesh.setAutoUpdate(false));
      js.fire(mesh.playUpdate());
      _lifecycle = AppLifecycleListener(
        onResume: () {
          if (_now() - _playAt > 10 * 60000) {
            _playAt = _now();
            js.fire(mesh.playUpdate());
          }
        },
      );
      _playAt = _now();
      return;
    }
    js.fire(version());
    _run();
    _timer = Timer.periodic(const Duration(hours: 6), (_) => _run());
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_now() - state.update.checkedAt > 10 * 60000) _run();
      },
    );
    if (native) {
      bool? last;
      void watch() {
        final on = state.settings.autoUpdate;
        if (on == last) return;
        last = on;
        final bridge = mesh;
        js.fire(
          bridge is MeshBridge
              ? bridge.setUpdatePolicy(on, false)
              : bridge.setAutoUpdate(on),
        );
      }

      _settingsWatch = watch;
      state.addListener(watch);
      watch();
    }
  }

  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    final w = _settingsWatch;
    if (w != null) state.removeListener(w);
  }
}
