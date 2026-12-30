import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path_provider/path_provider.dart';

// Only decrypted player copies. Gallery drafts and source files do not
// belong to a player and must never be removed when the screen locks.
final playbackEpoch = ValueNotifier<int>(0);
final _playbackFiles = <String>{};

Future<void> revokePlayback() async {
  final paths = _playbackFiles.toList();
  playbackEpoch.value++;
  await Future.wait(paths.map(deleteMedia));
}

Future<Directory> _root() async {
  final base = await getApplicationCacheDirectory();
  return Directory('${base.path}/att');
}

Future<Directory> _dir() async {
  final d = await _root();
  if (!d.existsSync()) await d.create(recursive: true);
  return d;
}

Future<void> wipeMediaCache({bool coldStart = false}) async {
  await revokePlayback();
  try {
    final d = await _root();
    Future<void> clean(Directory dir, RegExp? owned) async {
      try {
        if (await FileSystemEntity.type(dir.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          return;
        }
        if (owned == null) {
          await dir.delete(recursive: true);
          return;
        }
        await for (final entry in dir.list(followLinks: false)) {
          if (entry is! File || !owned.hasMatch(entry.uri.pathSegments.last)) continue;
          if (dir.path == d.parent.path &&
              DateTime.now().difference(await entry.lastModified()).inDays < 1) {
            continue;
          }
          await deleteMedia(entry.path);
        }
      } on FileSystemException {
        // A missing file in one cache must not skip the other directories.
      }
    }
    await Future.wait([
      clean(d, null),
      if (coldStart) ...[
        clean(Directory('${d.parent.path}/chat-camera'), RegExp(r'^Messenger-[0-9]+\.(jpg|mp4)$')),
        clean(Directory('${d.parent.path}/chat-photos'), RegExp(r'^(in|view)-[0-9]+\.img$')),
        clean(d.parent, RegExp(r'^bk-[0-9]+\.enc$')),
      ],
    ]);
  } catch (_) {}
}

String _random() {
  final r = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

String extFor(String mime) =>
    switch (mime.split(';').first.trim().toLowerCase()) {
      'video/mp4' => '.mp4',
      'video/webm' => '.webm',
      'video/quicktime' => '.mov',
      'video/3gpp' => '.3gp',
      'video/x-matroska' => '.mkv',
      'audio/mp4' || 'audio/aac' || 'audio/x-m4a' => '.m4a',
      'audio/webm' => '.webm',
      'audio/ogg' => '.ogg',
      'audio/mpeg' => '.mp3',
      'audio/wav' || 'audio/x-wav' => '.wav',
      _ => '',
    };

Future<String> newMediaPath([String ext = '']) async =>
    '${(await _dir()).path}/${_random()}$ext';

Future<String> writeMedia(Uint8List bytes, String mime, {int? epoch}) async {
  final opened = epoch ?? playbackEpoch.value;
  final path = await newMediaPath(extFor(mime));
  if (opened != playbackEpoch.value) throw StateError('media_locked');
  _playbackFiles.add(path);
  try {
    await File(path).writeAsBytes(bytes, flush: true);
    if (opened != playbackEpoch.value) throw StateError('media_locked');
    return path;
  } catch (_) {
    // The caller has not received the path yet. A failed write or flush
    // can still leave part of the decrypted attachment on disk.
    await deleteMedia(path);
    rethrow;
  }
}

Future<void> deleteMedia(String? path) async {
  if (path == null) return;
  try {
    final f = File(path);
    if (f.existsSync()) await f.delete();
    _playbackFiles.remove(path);
  } catch (_) {}
}

// Only abandoned player files created by newMediaPath. Never recurse, follow
// links, touch a current player, or inspect a chat's original attachment.
Future<int> stalePlaybackBytes({bool purge = false, Directory? directory}) async {
  final dir = directory ?? await _root();
  if (await FileSystemEntity.type(dir.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    return 0;
  }
  // M4A names may be unsent recordings. Never sweep that extension.
  final owned = RegExp(r'^[a-f0-9]{32}(\.(mp4|webm|mov|3gp|mkv|mp3|ogg|wav))?$');
  final before = DateTime.now().subtract(const Duration(days: 1));
  var bytes = 0;
  await for (final entry in dir.list(followLinks: false)) {
    if (entry is! File || !owned.hasMatch(entry.uri.pathSegments.last)) continue;
    try {
      final info = await entry.stat();
      if (info.type != FileSystemEntityType.file ||
          !info.modified.isBefore(before) || _playbackFiles.contains(entry.path)) {
        continue;
      }
      if (purge) await entry.delete();
      bytes += info.size;
    } on FileSystemException {
      continue;
    }
  }
  return bytes;
}
