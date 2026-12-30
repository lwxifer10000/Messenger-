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
  test('220 manual cleanup spares drafts, links, recent files and active players', () async {
    final old = DateTime.now().subtract(const Duration(days: 3));
    final abandoned = await File(await newMediaPath('.mp4')).writeAsString('old');
    final draft = await File(await newMediaPath('.m4a')).writeAsString('draft');
    final recent = await File(await newMediaPath('.mp4')).writeAsString('new');
    final active = File(await writeMedia(Uint8List(5), 'video/mp4'));
    final link = await Link(await newMediaPath('.mp4')).create(draft.path);
    for (final file in [abandoned, draft, active]) {
      await file.setLastModified(old);
    }
    expect(await stalePlaybackBytes(), 3);
    expect(await abandoned.exists(), isTrue);
    expect(await stalePlaybackBytes(purge: true), 3);
    expect(await abandoned.exists(), isFalse);
    for (final entity in [draft, active, recent, link]) {
      expect(await entity.exists(), isTrue);
    }
    await revokePlayback();
  });
  test(
    'locking purges player copies and refuses late writes without deleting drafts',
    () async {
      final draft = await File(await newMediaPath('.mp4')).create();
      final data = Uint8List.fromList([1, 2]);
      final epoch = playbackEpoch.value;
      final video = File(await writeMedia(data, 'video/mp4'));
      final voice = File(await writeMedia(data, 'audio/mp4'));
      await revokePlayback();
      expect(await video.exists(), isFalse);
      expect(await voice.exists(), isFalse);
      await expectLater(
        writeMedia(data, 'audio/mp4', epoch: epoch),
        throwsStateError,
      );
      expect(await draft.exists(), isTrue);
      expect(draft.parent.listSync(), hasLength(1));
    },
  );

  test('211 cold start expires only abandoned backup spools', () async {
    final old = await File('${cache.path}/bk-123.enc').create();
    final live = await File('${cache.path}/bk-456.enc').create();
    final keep = await File('${cache.path}/bk-other.enc').create();
    for (final f in [old, keep]) {
      await f.setLastModified(DateTime.now().subtract(const Duration(days: 2)));
    }
    await wipeMediaCache(coldStart: true);
    expect(await old.exists(), false);
    expect(await live.exists(), true);
    expect(await keep.exists(), true);
  });

  test('cold start cleans only owned camera and photo cache entries', () async {
    Future<File> file(String path) =>
        File('${cache.path}/$path').create(recursive: true);
    final one = await file('chat-camera/Messenger-123.jpg');
    final two = await file('chat-photos/view-356.img');
    final private = await file('chat-camera/keep.jpg');
    await wipeMediaCache(coldStart: true);
    expect(await one.exists(), isFalse);
    expect(await two.exists(), isFalse);
    expect(await private.exists(), isTrue);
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
