import 'package:flutter/widgets.dart';

import '../core/app_state.dart';
import '../mesh/native_mesh_bridge.dart';
import '../util/js_compat.dart' as js;

Map<String, Object?> backupMeta(RipploState state, String appVersion) {
  final p = state.profile;
  return {
    'app': appVersion,
    'created': js.now(),
    if (p != null) 'ripploId': p.ripploId,
  };
}

String groupCode(String s) {
  final digits = js.cut(s.replaceAll(RegExp(r'\D'), ''), 0, 30);
  return RegExp(r'.{1,5}').allMatches(digits).map((m) => m.group(0)!).join(' ');
}

String backupErrorKey(String? code) => switch (code) {
  'window_protection' ||
  'bad_code' ||
  'bad_file' ||
  'need_factor' ||
  'auth_failed' ||
  'permission' ||
  'space' ||
  'incomplete' ||
  'storage' ||
  'invalid_source' => 'bk_$code',
  _ => 'bk_failed',
};

Future<bool> saveBackup(
  Mesh mesh,
  String mode,
  Map<String, Object?> metadata,
) async {
  final result = await mesh.backupCreate(mode, metadata);
  if (mode == 'auto' && result['skipped'] == true) return false;
  final size = result['size'];
  if (result['ok'] != true || size is! int || size <= 0) {
    throw const MeshError('incomplete', 'incomplete');
  }
  return true;
}

Future<void> autoBackup(Mesh mesh, RipploState state, String appVersion) async {
  if (!mesh.isNative) return;
  try {
    final s = await mesh.backupStatus();
    if (js.truthy(s['enabled']) && js.truthy(s['folder'])) {
      await saveBackup(mesh, 'auto', backupMeta(state, appVersion));
    }
  } on MeshError catch (error) {
    // Background errors are also recorded by Android for the backup card.
    debugPrint('Automatic backup: ${backupErrorKey(error.code)}');
  } catch (error) {
    debugPrint('Automatic backup: ${error.runtimeType}');
  }
}

AppLifecycleListener startBackup(
  Mesh mesh,
  RipploState state,
  String appVersion,
) {
  js.fire(autoBackup(mesh, state, appVersion));
  return AppLifecycleListener(
    onResume: () => js.fire(autoBackup(mesh, state, appVersion)),
  );
}
