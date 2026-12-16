import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/attachment_file_cache.dart';

// Simulate the filesystem accepting part of a decrypted attachment and
// then reporting a write failure. No large files or disk quota changes.
class _InterruptedFile implements File {
  _InterruptedFile(this.file, this.failure);
  final File file;
  final FileSystemException failure;

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await file.writeAsBytes(bytes.take(2).toList(), mode: mode, flush: flush);
    throw failure;
  }

  @override
  bool existsSync() => file.existsSync();
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory cache;
  setUp(() {
    cache = Directory.systemTemp.createTempSync('messenger_media_test_');
    messenger.setMockMethodCallHandler(channel, (_) async => cache.path);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    cache.deleteSync(recursive: true);
  });
  for (final mime in ['video/mp4', 'audio/mp4']) {
    test(
      'an interrupted $mime write removes only its own partial file',
      () async {
        final original = Uint8List.fromList([1, 2, 3, 4]);
        final existing = await writeMedia(original, mime);
        final parent = Zone.current;
        final failure = FileSystemException('partial write');
        await IOOverrides.runZoned(
          () async {
            await expectLater(
              writeMedia(original, mime),
              throwsA(same(failure)),
            );
          },
          createFile: (path) =>
              _InterruptedFile(parent.run(() => File(path)), failure),
        );
        final files = cache.listSync(recursive: true).whereType<File>();
        expect(files.map((file) => file.path), [existing]);
        expect(await File(existing).readAsBytes(), original);
        await deleteMedia(existing);
        expect(File(existing).existsSync(), isFalse);
      },
    );
  }
}
