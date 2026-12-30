import 'dart:ffi' show Abi;

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/services/app_updater.dart';
import 'package:ripplo/translations.dart' show t;
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:ripplo/data/github_api_cache.dart';

import 'sec_mesh.dart';

final hex = 'a' * 64;
const apk =
    'https://github.com/lwxifer10000/Messenger-/releases/download/v1.2.3/Messenger-v1.2.3.apk';

Map<String, Object?> release({
  String? digest,
  String body = '',
  String url = apk,
}) => {
  'tag_name': 'v1.2.3',
  'html_url': 'https://github.com/lwxifer10000/Messenger-/releases/tag/v1.2.3',
  'body': body,
  'assets': [
    <String, Object?>{
      'name': 'Messenger-v1.2.3.apk',
      'browser_download_url': url,
      'digest': ?digest,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecMesh mesh;
  late RipploState state;
  late UiState ui;
  late Object? Function(String url) respond;
  late bool online;
  late int clock;

  Updater make({
    bool native = true,
    String version = '1.0.0',
    Abi abi = Abi.androidArm64,
  }) => Updater(
    mesh: mesh,
    state: state,
    ui: ui,
    native: native,
    abi: () => abi,
    getJson: (url, {maxAge}) async {
      final result = respond(url);
      return url.contains('?per_page') && result is Map ? [result] : result;
    },
    currentVersion: () async => version,
    online: () => online,
    minCheck: Duration.zero,
    now: () => clock,
  );

  setUp(() {
    mesh = SecMesh();
    state = RipploState();
    ui = UiState();
    online = true;
    clock = 10 * 3600 * 1000;
    respond = (_) => release(digest: 'sha256:$hex');
  });

  test('newer compares numerically and ignores v prefix', () {
    expect(newer('1.10.0', '1.9.9'), isTrue);
    expect(newer('v2.0.0', '1.99.99'), isTrue);
    expect(newer('1.0.0', '1.0.0'), isFalse);
    expect(newer('1.0.0', '1.0.1'), isFalse);
    expect(newer('1.0', '1.0.0'), isFalse);
    expect(newer('1.0.1', '1.0'), isTrue);
  });

  test('hashOf prefers digest then body line', () {
    expect(hashOf(release(digest: 'sha256:$hex'), 'Messenger-v1.2.3.apk'), hex);
    expect(
      hashOf(
        release(body: 'x\n  ${'b' * 64}  Messenger-v1.2.3.apk\n'),
        'Messenger-v1.2.3.apk',
      ),
      'b' * 64,
    );
    expect(
      hashOf(
        release(body: '${'b' * 63} Messenger-v1.2.3.apk'),
        'Messenger-v1.2.3.apk',
      ),
      isNull,
    );
    expect(hashOf(release(), 'Messenger-v1.2.3.apk'), isNull);
  });

  test('an upstream Ripplo APK is not a Messenger update', () async {
    respond = (_) => {
      ...release(),
      'assets': [
        {'name': 'Ripplo-v1.2.3.apk', 'browser_download_url': apk},
      ],
    };
    await make().checkUpdate();
    expect(state.update.available, isFalse);
    expect(state.update.apkUrl, isNull);
    expect(ui.confirm, isNull);
  });

  test(
    'download size belongs to selected APK and notes omit metadata',
    () async {
      final item = release(
        digest: 'sha256:$hex',
        body: '<!-- internal -->Changes\nAPK SHA-256: abc',
      );
      (item['assets'] as List).first['size'] = 34567;
      respond = (_) => item;
      await make().checkUpdate();
      expect(state.update['downloadSize'], 34567);
      expect(state.update['notes'], 'Changes');
      expect(state.update['verified'], isFalse);
    },
  );

  test('checkUpdate sets state and prompts', () async {
    await make().checkUpdate();
    expect(state.update.available, isTrue);
    expect(state.update.latest, '1.2.3');
    expect(state.update.apkUrl, apk);
    expect(state.update.sha256, hex);
    expect(state.update.checking, isFalse);
    expect(ui.confirm, isNotNull);
  });

  Map<String, Object?> devRelease(int n, {bool pre = true}) => {
    'tag_name': 'dev-$n',
    'prerelease': pre,
    'html_url':
        'https://github.com/lwxifer10000/Messenger-/releases/tag/dev-$n',
    'body': '',
    'assets': [
      {
        'name': 'Messenger-dev-$n.apk',
        'browser_download_url':
            '$projectUrl/releases/download/dev-$n/Messenger-dev-$n.apk',
        'digest': 'sha256:$hex',
      },
    ],
  };

  Updater makeDev(int build) => Updater(
    mesh: mesh,
    state: state,
    ui: ui,
    native: true,
    getJson: (url, {maxAge}) async {
      final result = respond(url);
      return url.contains('?per_page') && result is Map ? [result] : result;
    },
    currentVersion: () async => '1.0.0',
    isDev: () async => true,
    currentBuild: () async => build,
    online: () => online,
    minCheck: Duration.zero,
    now: () => clock,
  );

  test('dev build only follows dev prereleases', () async {
    final urls = <String>[];
    respond = (url) {
      urls.add(url);
      return [
        release(digest: 'sha256:$hex'),
        devRelease(57, pre: false),
        devRelease(12),
        devRelease(40),
      ];
    };
    await makeDev(10).checkUpdate();
    expect(urls.single, contains('per_page'));
    expect(state.update.latest, 'dev-40');
    expect(state.update.available, isTrue);
    expect(
      state.update.apkUrl,
      '$projectUrl/releases/download/dev-40/Messenger-dev-40.apk',
    );
  });

  test('dev build ignores main release and equal build', () async {
    respond = (_) => [release(digest: 'sha256:$hex'), devRelease(40)];
    await makeDev(40).checkUpdate();
    expect(state.update.available, isFalse);
    respond = (_) => [release(digest: 'sha256:$hex')];
    await makeDev(1).checkUpdate();
    expect(state.update.available, isFalse);
  });

  test('main build never reads dev releases', () async {
    final urls = <String>[];
    respond = (url) {
      urls.add(url);
      return release(digest: 'sha256:$hex');
    };
    await make().checkUpdate();
    expect(
      urls.single,
      'https://api.github.com/repos/lwxifer10000/Messenger-/releases?per_page=30',
    );
    expect(devBuild('dev-7'), 7);
    expect(devBuild('v1.2.3'), -1);
  });

  const raw =
      'https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/1.2.3/Messenger-v1.2.3.apk';
  Map<String, Object?> branchRelease() => {
    ...release(body: '[APK]($raw)\n${hex.toUpperCase()}  Messenger-v1.2.3.apk'),
    'assets': [],
    'prerelease': true,
  };

  test(
    'official ARM64 asset goes to the installer, mirrors are refused',
    () async {
      final asset = apk.replaceFirst('.apk', '-arm64-v8a.apk');
      String url = asset;
      respond = (_) => {
        ...release(body: '<!-- messenger-abi -->'),
        'assets': [
          {
            'name': 'Messenger-v1.2.3-arm64-v8a.apk',
            'browser_download_url': url,
            'digest': 'sha256:$hex',
          },
        ],
      };
      final u = make();
      await u.checkUpdate(true);
      await ui.confirm!.onOk();
      expect(mesh.installs.single, (asset, hex, true));
      await make(abi: Abi.androidArm).checkUpdate();
      expect(state.update.available, isFalse);
      for (final invalid in [
        asset.replaceFirst('github.com', 'github.com.invalid'),
        '$asset?other=1',
        asset.replaceFirst('v1.2.3/', 'v3.0.0/'),
      ]) {
        url = invalid;
        await u.checkUpdate(true);
        expect(state.update.available, isFalse);
        expect(validInstall(invalid, hex), isFalse);
      }
    },
  );

  test('preview channel survives more than one page of releases', () async {
    for (final (tag, draft, expected) in [
      ('v1.0.0', false, true),
      ('v0.9.9', false, false),
      ('v1.0.0', true, false),
    ]) {
      respond = (url) => url.endsWith('/tags/v1.0.0')
          ? {'tag_name': tag, 'draft': draft, 'prerelease': true}
          : [branchRelease()];
      await make().checkUpdate(true);
      expect(state.update.available, expected);
    }
  });

  test(
    'manual recheck after dismissal bypasses only automatic prompt delay',
    () async {
      final u = make();
      await u.checkUpdate();
      final pending = ui.confirm;
      await u.checkUpdate(true);
      expect(ui.confirm, same(pending));
      ui.confirm = null;
      await u.checkUpdate();
      expect(ui.confirm, isNull);
      await u.checkUpdate(true);
      expect(ui.confirm, isNotNull);
    },
  );

  test('only Android ARM64 receives the architecture-specific APK', () async {
    const cpus = {Abi.androidArm64: 'arm64-v8a'};
    final notes = StringBuffer('<!-- messenger-abi -->\n');
    final sums = <String, String>{};
    for (final cpu in cpus.values) {
      final url = raw.replaceFirst('.apk', '-$cpu.apk');
      final sum = ('${sums.length + 1}' * 64);
      sums[cpu] = sum;
      notes.writeln('[APK]($url)\n$sum  Messenger-v1.2.3-$cpu.apk');
    }
    respond = (_) => {
      ...branchRelease(),
      'body': notes.toString(),
      'prerelease': false,
    };
    for (final item in cpus.entries) {
      final updater = make(abi: item.key);
      await updater.checkUpdate();
      await updater.install();
      final url = raw.replaceFirst('.apk', '-${item.value}.apk');
      expect(mesh.installs.last, (url, sums[item.value], true));
      mesh.hash = sums[item.value]!;
      await make(abi: item.key, version: '1.2.3').checkIntegrity();
      expect(state.integrity.status, 'ok');
    }
    await make(abi: Abi.androidArm).checkUpdate();
    expect(state.update.apkUrl, isNull);
    await make(abi: Abi.androidX64).checkUpdate();
    expect(state.update.apkUrl, isNull);
    expect(
      validInstall(raw.replaceFirst('.apk', '-arm64-v8a.apk?other'), hex),
      isFalse,
    );
    expect(
      validInstall(raw.replaceFirst('.apk', '-../../file.apk'), hex),
      isFalse,
    );
  });

  test(
    'test versions offer the single APK, stable installs ignore previews',
    () async {
      respond = (_) => [branchRelease()];
      await make().checkUpdate();
      expect(state.update.available, isFalse);
      respond = (_) => [
        branchRelease(),
        {'tag_name': 'v1.0.0', 'prerelease': true},
      ];
      final updater = make();
      await updater.checkUpdate();
      expect(state.update.available, isTrue);
      expect(state.update.apkUrl, raw);
      await ui.confirm!.onOk();
      expect(mesh.installs.single, (raw, hex, true));
      mesh.hash = hex;
      respond = (_) => branchRelease();
      await make(version: '1.2.3').checkIntegrity();
      expect(state.integrity.status, 'ok');
    },
  );

  test('other repositories, wrong versions, drafts and incomplete APKs are skipped', () async {
    respond = (_) => [
      release(
        digest: 'sha256:$hex',
        url: apk.replaceAll('lwxifer10000', 'other'),
      ),
      release(digest: 'sha256:$hex', url: apk.replaceFirst('1.2.3', '2.3.4')),
      {...release(digest: 'sha256:$hex'), 'draft': true},
      {
        ...branchRelease(),
        'prerelease': false,
        'body': '[APK]($raw.001)\n$hex  Messenger-v1.2.3.apk',
      },
      release(),
    ];
    await make().checkUpdate();
    expect(state.update.available, isFalse);
    expect(state.update.apkUrl, isNull);
    expect(ui.confirm, isNull);
  });

  test('empty feed revokes a previous offer and its open prompt', () async {
    final updater = make();
    await updater.checkUpdate();
    respond = (_) => [];
    await updater.checkUpdate();
    expect(state.update.available, isFalse);
    await ui.confirm!.onOk();
    expect(mesh.installs, isEmpty);
  });

  test('no reference hash is not evidence that the APK was modified', () async {
    mesh.hash = hex;
    respond = (_) => release();
    await make(version: '1.2.3').checkIntegrity();
    expect(state.integrity.status, 'unsupported');
  });

  test('disabled automatic checks make no requests at startup', () async {
    state.settings.autoUpdate = false;
    final requests = <String>[];
    respond = (url) {
      requests.add(url);
      return [];
    };
    final updater = make();
    await updater.start();
    await Future<void>.delayed(Duration.zero);
    expect(requests, isEmpty);
    await updater.checkUpdate(true);
    expect(requests, isNotEmpty);
    updater.dispose();
  });

  test('no update when current is latest', () async {
    await make(version: '1.2.3').checkUpdate();
    expect(state.update.available, isFalse);
    expect(ui.confirm, isNull);
  });

  test('prompt is rate limited', () async {
    final u = make();
    await u.checkUpdate();
    ui.confirm = null;
    await u.checkUpdate();
    expect(ui.confirm, isNull);
    clock += 7 * 3600 * 1000;
    await u.checkUpdate();
    expect(ui.confirm, isNotNull);
  });

  test('offline skips check, errors reported', () async {
    online = false;
    await make().checkUpdate();
    expect(state.update.latest, isNull);
    online = true;
    respond = (_) => throw GhError('503');
    await make().checkUpdate();
    expect(state.update.error, '503');
  });

  test('install gating rejects non-https and bad hash', () async {
    respond = (_) =>
        release(digest: 'sha256:$hex', url: 'http://evil.test/a.apk');
    final u = make();
    await u.checkUpdate();
    await u.install();
    expect(mesh.installs, isEmpty);
    expect(state.update.error, isNotNull);
    respond = (_) => release(digest: 'sha256:zz');
    await u.checkUpdate();
    await u.install();
    expect(mesh.installs, isEmpty);
  });

  test('install passes verified url and sha', () async {
    final u = make();
    await u.checkUpdate();
    await u.install(false);
    expect(mesh.installs, [(apk, hex, false)]);
    expect(state.update.installing, isFalse);
    expect(state.update.progress, isNull);
  });

  test('230 installation delays, blocked prompts and low storage retain separate explanations', () async {
    final u = make();
    await u.checkUpdate();
    for (final (message, key) in [
      ('install failed -1: installer timed out', 'updatePending230'),
      ('install failed -1: cannot show installer', 'updatePrompt230'),
      ('install failed -1: cannot open installer', 'updatePrompt230'),
      ('install failed 6: no room', 'updateSpace230'),
      ('install failed 3: cancelled', 'updateCancelled'),
      ('busy', 'updateBusy'),
    ]) {
      mesh.installError = MeshError('x', message);
      await u.install();
      expect(state.update.error, t(key));
      expect(state.update.installing, isFalse);
      expect(state.update.progress, isNull);
    }
    expect(mesh.installs.length, 6);
  });

  test('install error is surfaced', () async {
    mesh.installError = const MeshError('x', 'boom');
    final u = make();
    await u.checkUpdate();
    await u.install();
    expect(state.update.error, 'boom');
    expect(state.update.installing, isFalse);
  });

  test('web build opens release page instead of installing', () async {
    final opened = <String>[];
    final u = Updater(
      mesh: mesh,
      state: state,
      ui: ui,
      native: false,
      getJson: (url, {maxAge}) async {
        final result = respond(url);
        return url.contains('?per_page') && result is Map ? [result] : result;
      },
      currentVersion: () async => '1.0.0',
      openUrl: opened.add,
      minCheck: Duration.zero,
    );
    await u.checkUpdate();
    await ui.confirm!.onOk();
    expect(mesh.installs, isEmpty);
    expect(opened, hasLength(1));
  });

  test('integrity ok, mismatch, offline, unsupported', () async {
    mesh.hash = hex.toUpperCase();
    respond = (_) => release(digest: 'sha256:$hex');
    final u = make(version: '1.2.3');
    await u.checkIntegrity();
    expect(state.integrity.status, 'ok');
    mesh.hash = 'c' * 64;
    await u.checkIntegrity();
    expect(state.integrity.status, 'mismatch');
    respond = (_) => throw GhError('rate', code: 'rate', until: 1);
    await u.checkIntegrity();
    expect(state.integrity.status, 'offline');
    respond = (_) => release(digest: 'sha256:$hex');
    mesh.hash = null;
    await u.checkIntegrity();
    expect(state.integrity.status, 'unsupported');
    await make(native: false).checkIntegrity();
    expect(state.integrity.status, 'unsupported');
  });

  test('integrity offline when no network', () async {
    mesh.hash = hex;
    online = false;
    await make().checkIntegrity();
    expect(state.integrity.status, 'offline');
  });

  test('play build disables auto update and skips checks', () async {
    mesh.played = true;
    final u = make();
    await u.start();
    expect(state.fromPlay, isTrue);
    expect(state.integrity.status, 'unsupported');
    expect(mesh.calls, contains('auto:false'));
    expect(state.update.latest, isNull);
    u.dispose();
  });
}
