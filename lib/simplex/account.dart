import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../core/app_instances.dart' as app;
import 'chat.dart';
import 'native_runtime.dart';

bool get simplexSupported =>
    const bool.fromEnvironment('MESSENGER_SMP') &&
    Platform.isAndroid &&
    Abi.current() == Abi.androidArm64;

Future<SimplexChat> openMobileRelay() async {
  final id = app.state.profile?.ripploId;
  if (!simplexSupported ||
      id == null ||
      id.isEmpty ||
      app.state.insecureStorage) {
    throw const SxException('sxUnavailable');
  }
  if (app.core.internet.radioOnly) throw const SxException('sxRadio');
  final db = app.core.db;
  final scope = sha256.convert(utf8.encode(id)).toString();
  final root = await getApplicationSupportDirectory();
  final dir = Directory('${root.path}/mobile-smp/$scope');
  await dir.create(recursive: true);
  final slot = 'mobileSmpKey/$scope';
  var key = await db.get('kv', slot) as String?;
  if (key == null) {
    // Don't overwrite an existing encrypted database when the key is missing.
    if (!await dir.list().isEmpty) throw const SxException('sxUnavailable');
    final rng = Random.secure();
    key = List.generate(
      32,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await db.put('kv', slot, key);
  }
  if (!identical(db, app.core.db)) throw const SxException('sxUnavailable');
  final terms = await rootBundle.loadString('assets/simplex-conditions.md');
  if (terms.trim().isEmpty) throw const SxException('sxUnavailable');
  return SimplexChat(
    operatorTerms: terms,
    await NativeSimplex.open('${dir.path}/chat', key),
    filesFolder: '${dir.path}/files',
  );
}
