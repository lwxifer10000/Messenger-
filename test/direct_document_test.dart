import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/direct_document.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/ui/components/chat_document.dart';
import 'package:ripplo/util/byte_encoding.dart' show b64;

void main() {
  // A transfer is cancelled if the user replaces the active settings object.
  final relayProfile = RtcOptions.turn('turns:relay.example.org:443', 'user', 'test');
  TestWidgetsFlutterBinding.ensureInitialized();
  final platform =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const bytes = 3200000001;
  late DirectDocuments files;
  late List<Map<String, Object?>> signals;
  late List<MethodCall> commands;
  late int alerts;
  late bool online;
  Map<String, Object?> invite() => {
    'id': 'ab' * 16,
    't': 'fileOffer',
    'size': bytes,
    'name': '../../clip.mp4',
    'key': b64(Uint8List(32)),
    'ts': DateTime.now().millisecondsSinceEpoch,
  };
  setUp(() {
    signals = [];
    commands = [];
    alerts = 0;
    online = true;
    files = DirectDocuments((peer, n) => online ? 'n' : null, (
      id,
      node,
      msg,
    ) async {
      signals.add(msg);
    }, (_) => alerts++);
    platform.setMockMethodCallHandler(documentChannel, (call) async {
      commands.add(call);
      if (call.method == 'pick') {
        return {'token': 'one', 'name': 'clip.mp4', 'size': bytes};
      }
      return true;
    });
  });
  tearDown(() {
    files.cancel(remote: true);
    platform.setMockMethodCallHandler(documentChannel, null);
  });
  test(
    'auto acceptance is bounded and ignores disguised executable offers',
    () {
      for (final name in [
        'recording.m4a',
        'photo.jpg',
        'clip.mp4',
        'letter.pdf',
      ]) {
        expect(autoAttachmentAllowed(name, autoAttachmentMax), true);
        expect(autoAttachmentAllowed(name, autoAttachmentMax + 1), false);
      }
      expect(autoAttachmentAllowed('bad.APK.jpg', 1), false);
    },
  );
  for (final enabled in [false, true]) {
    test(
      'direct file auto acceptance enabled=$enabled without a picker',
      () async {
        var saved = false;
        files = DirectDocuments(
          (peer, n) => 'n',
          (_, _, _) async {},
          (_) => alerts++,
          autoAccept: (id) => enabled && id == 'a',
          storePrivate: (f, id, key) async {
            expect(id, hasLength(32));
            expect(key, hasLength(32));
            saved = true;
            return true;
          },
        );
        platform.setMockMethodCallHandler(documentChannel, (call) async {
          commands.add(call);
          expect(call.method, 'receivePrivate');
          Object? result;
          await platform.handlePlatformMessage(
            documentChannel.name,
            documentChannel.codec.encodeMethodCall(
              MethodCall('privateReady', Uint8List(32)),
            ),
            (bytes) => result = documentChannel.codec.decodeEnvelope(bytes!),
          );
          return result;
        });
        files.receive('a', invite()..['size'] = inlineFileMax + 1);
        await Future<void>.delayed(Duration.zero);
        expect(saved, enabled);
        expect(files.current!.inHistory, enabled);
        expect(commands.length, enabled ? 1 : 0);
        expect(alerts, enabled ? 0 : 1);
      },
    );
  }
  testWidgets('a brief local outage starts exactly one stream', (tester) async {
    expect(files.stage('a', 'report.pdf', bytes, 'pdf'), isTrue);
    online = false;
    final offer = files.current!;
    final pending = files.start(offer);
    expect(offer.recovering, isTrue);
    expect(commands, isEmpty);
    online = true;
    await tester.pump(const Duration(milliseconds: 310));
    await pending;
    expect(commands.where((c) => c.method == 'sendStream'), hasLength(1));
    expect(signals.where((s) => s['t'] == 'fileOffer'), hasLength(1));
    expect(offer.recovering, isFalse);
    expect(offer.outcome, 'status_delivered');
  });

  testWidgets('cancel during local recovery never submits the pick', (tester) async {
    expect(files.stage('a', 'archive.zip', bytes, 'zip'), isTrue);
    online = false;
    final pending = files.start(files.current!);
    files.cancel(remote: true);
    online = true;
    await tester.pump(const Duration(milliseconds: 310));
    await pending;
    expect(commands.where((c) => c.method == 'sendStream'), isEmpty);
    expect(commands.where((c) => c.method == 'discardPick'), hasLength(1));
    expect(signals, isEmpty);
  });

  test('documents share the local queue only within one selection', () {
    final batch = Object();
    expect(files.stage('a', '1.zip', bytes, 'a1', fileBatch: batch), isTrue);
    expect(files.stage('a', '2.zip', bytes, 'a2', fileBatch: batch), isTrue);
    expect(files.stage('b', '3.zip', bytes, 'b1', fileBatch: batch), isFalse);
    expect(
      files.stage('a', '4.zip', bytes, 'a3', fileBatch: Object()),
      isFalse,
    );
    expect(files.remaining, 1);
    expect(files.current!.album, isNull);
  });
  group('gallery', () {
    final errors = <String>[], inline = <String>[];
    Future<void> select(
      List<Map<String, Object>> rows, {
      bool active = true,
      bool direct = true,
      bool videos = false,
    }) async {
      errors.clear();
      inline.clear();
      platform.setMockMethodCallHandler(documentChannel, (call) async {
        commands.add(call);
        if (call.method == 'pickGallery') return rows;
        if (call.method == 'sendStream') return true;
        return null;
      });
      await ChatDocuments.pickGallery(
        documents: files,
        peer: 'a',
        slots: 7,
        videos: videos,
        direct: direct,
        stillHere: () => active,
        onInline: (path, mime) => inline.add(path),
        onError: errors.add,
      );
    }

    test(
      'gallery streams one mixed selection in order and cancels the rest',
      () async {
        files = DirectDocuments(
          (peer, n) => null,
          (_, _, _) async {},
          (_) {},
          options: (_) => relayProfile,
          storePhoto: (_, _, _) async => true,
        );
        final rows = [
          {
            'token': 'one',
            'size': 1024,
            'type': 'image/jpeg',
            'name': 'Messenger.jpg',
          },
          {
            'token': 'two',
            'size': 2048,
            'type': 'video/mp4',
            'name': 'Messenger.mp4',
          },
        ];
        await select(rows);
        expect(commands.single.arguments['limit'], 7);
        expect(files.remaining, 1);
        expect(errors, isEmpty);
        final first = files.current!;
        await files.start(first);
        await Future<void>.delayed(Duration.zero);
        expect(
          commands
              .where((c) => c.method == 'sendStream')
              .map((c) => c.arguments['token']),
          ['one', 'two'],
        );
        expect(files.current!.albumVideo, true);
        expect(files.current!.album, '${first.album!.split(":").first}:1');
        expect(files.remaining, 0);
        await select(rows);
        files.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(files.current, isNull);
        expect(files.remaining, 0);
        expect(
          commands
              .where((c) => c.method == 'discardPick')
              .map((c) => c.arguments['token']),
          contains('two'),
        );
      },
    );
    Map<String, Object> video(int size) => {
      'token': 'private',
      'size': size,
      'type': 'video/mp4',
      'name': 'clip.mp4',
    };
    test(
      'Internet photo offers use a private photo stream instead of a document',
      () async {
        files = DirectDocuments(
          (peer, n) => null,
          (_, _, _) async {},
          (_) {},
          options: (_) => relayProfile,
          storePhoto: (_, _, _) async => true,
        );
        await select([
          {
            'token': 'source',
            'size': 123456,
            'type': 'image/jpeg',
            'name': 'gallery.jpg',
          },
        ]);
        expect(commands.single.arguments['stream'], true);
        expect(files.current!.photo, true);
        expect(files.current!.video, false);
        expect(errors, isEmpty);
      },
    );

    test(
      'mixed selection keeps small previews and streams exactly 2 GB',
      () async {
        await select([
          {'path': 'preview', 'size': inlineFileMax, 'type': 'image/png'},
          video(2000000000),
        ]);
        expect(commands.single.arguments['limit'], 7);
        expect(inline, ['preview']);
        expect(errors, isEmpty);
        expect(files.current!.size, 2000000000);
        expect(files.current!.name, 'clip.mp4');
        expect(files.current!.started, isFalse);
        expect(signals, isEmpty);
      },
    );

    test('video shortcut keeps thumbnail private during streaming', () async {
      await select([
        {...video(2000000000), 'frame': Uint8List(123), 'durationMs': 45230},
      ], videos: true);
      expect(commands.single.arguments['videos'], isTrue);
      final item = files.current!;
      expect(item.video, isTrue);
      expect(item.preview?.length, 123);
      expect(item.durationMs, 45230);
      await files.start(item);
      expect(item.outcome, 'status_delivered');
      expect(signals.single.containsKey('frame'), isFalse);
      expect(signals.single.containsKey('token'), isFalse);
      expect(signals.single['size'], 2000000000);
    });

    test('Wi-Fi cannot bypass the gallery limit', () async {
      await select([video(2000000001)]);
      expect(commands.last.method, 'discardPick');
      expect(files.current, isNull);
      expect(errors, ['galleryLimit']);
      expect(inline, isEmpty);
    });

    test('never send to another chat or a group after returning', () async {
      await select([video(inlineFileMax + 1)], active: false);
      expect(commands.last.method, 'discardPick');
      expect(files.current, isNull);
      await select([video(inlineFileMax + 1)], direct: false);
      expect(commands.last.method, 'discardPick');
      expect(files.current, isNull);
      expect(signals, isEmpty);
    });

    test('internet image uses the authenticated file channel', () async {
      files = DirectDocuments(
        (peer, n) => null,
        (_, _, _) async {},
        (_) {},
        options: (_) => relayProfile,
      );
      await select([
        {...video(1999999999), 'name': 'photo.png', 'type': 'image/png'},
      ]);
      expect(commands.single.arguments['stream'], isTrue);
      expect(commands.single.arguments['limit'], 7);
      expect(files.current!.internet, isTrue);
      expect(files.current!.size, 1999999999);
      expect(files.current!.name, 'photo.png');
      expect(inline, isEmpty);
      expect(errors, isEmpty);
    });
  });
  test('limit depends on direct link', () {
    for (final medium in ['lan', 'wifi-aware', 'wifi-direct']) {
      expect(permitsStream(bytes, medium), isTrue);
    }
    for (final medium in ['ble', 'l2cap']) {
      expect(permitsStream(2000000000, medium), isTrue);
      expect(permitsStream(2000000001, medium), isFalse);
    }
    for (final medium in ['lora', 'mobile', 'smp', 'mqtt', null]) {
      expect(permitsStream(90000000, medium), isFalse);
    }
  });
  test('large selection only stages metadata until tapped', () async {
    final result = await ChatDocuments.pick(
      onLarge: (name, size, token) {
        expect(files.stage('a', name, size, token), isTrue);
      },
    );
    expect(result, isNull);
    expect(signals, isEmpty);
    expect(commands.single.method, 'pick');
    final f = files.current!;
    await files.start(f);
    await files.start(f);
    expect(commands.last.method, 'sendStream');
    expect(commands.last.arguments['size'], bytes);
    expect(signals.single['size'], bytes);
    expect(signals.single['repair'], 1);
    expect(commands.last.arguments['repair'], true);
    expect(signals.single.containsKey('token'), isFalse);
    expect(f.outcome, 'status_delivered');
  });
  test(
    'generate incoming video thumbnail only after successful save',
    () async {
      final saved = Completer<bool>();
      final paths = <String>[];
      platform.setMockMethodCallHandler(documentChannel, (c) async {
        paths.add(c.method);
        if (c.method == 'saveStream') return saved.future;
        return {'frame': Uint8List(15), 'durationMs': 4300};
      });
      files.receive('a', invite());
      final f = files.current!;
      final result = files.start(f);
      expect(f.preview, isNull);
      expect(paths, ['saveStream']);
      saved.complete(true);
      await result;
      await Future<void>.delayed(Duration.zero);
      expect(paths, ['saveStream', 'previewGallery']);
      expect(f.preview?.length, 15);
      expect(f.durationMs, 4300);
    },
  );

  test('no document written before consent, stops are bound to peer', () async {
    files.receive('a', invite());
    files.receive('b', invite());
    final f = files.current!;
    files.receive('b', {'id': f.id, 't': 'fileStop'});
    expect(files.current, same(f));
    expect(f.name, 'clip.mp4');
    expect(alerts, 1);
    expect(commands, isEmpty);
    await files.start(f);
    expect(commands.map((c) => c.method), ['saveStream', 'previewGallery']);
    expect(commands.first.arguments['repair'], false);
    expect(commands.last.arguments['offerId'], f.id);
    expect(f.outcome, 'documentSaved');
  });
  test(
    'reject malformed offers and do not switch transport on accept',
    () async {
      for (final bad in [
        {'key': 'abc'},
        {'size': -1},
        {'ts': 100},
        {'id': '../'},
      ]) {
        files.receive('a', invite()..addAll(bad));
      }
      expect(alerts, 0);
      files.receive('a', invite());
      online = false;
      await files.start(files.current!);
      expect(files.current!.outcome, 'streamInterrupted');
      expect(commands, isEmpty);
    },
  );

  test(
    'internet limit, route opt-in and encrypted-channel replay protection',
    () {
      RtcOptions? config;
      files = DirectDocuments(
        (peer, n) => null,
        (_, _, _) async {},
        (_) => alerts++,
        options: (_) => config,
        post: (_, msg) async => signals.add(msg),
      );
      final data = invite()
        ..addAll({'t': 'rtcFile', 'k': 'invite', 'v': 1, 'size': 2000000000});
      files.receiveInternet('a', data);
      expect(alerts, 0);
      config = RtcOptions.turn('turn.example.org:5349', 'u', 'p');
      for (final n in [-1, 0, 2000000001]) {
        files.receiveInternet('a', {...data, 'size': n});
      }
      expect(alerts, 0);
      files.receiveInternet('a', data);
      expect(files.current!.config!.relayOnly, isTrue);
      files.receiveInternet('b', {...data, 'k': 'stop'});
      expect(files.busy, isTrue);
      files.cancel();
      files.receiveInternet('a', data);
      expect(files.busy, isFalse);
      expect(alerts, 1);
      expect(signals.single['k'], 'stop');
    },
  );
  test(
    'loss of a local path never changes staged consent to internet',
    () async {
      files = DirectDocuments(
        (peer, n) => online ? 'local' : null,
        (_, _, _) async {},
        (_) {},
        options: (_) => relayProfile,
        post: (_, msg) async => signals.add(msg),
      );
      expect(files.stage('a', 'clip.mp4', 26000000, 'token'), isTrue);
      expect(files.current!.internet, isFalse);
      online = false;
      await files.start(files.current!);
      expect(signals, isEmpty);
      expect(commands.single.method, 'discardPick');
      expect(files.current!.outcome, 'streamInterrupted');
    },
  );

  test('late local invitation after cancellation stays closed', () {
    final offer = invite();
    files.receive('a', {'t': 'fileStop', 'id': offer['id']});
    files.receive('a', offer);
    expect(files.current, isNull);
    expect(alerts, 0);
    files.receive('b', offer);
    expect(alerts, 1);
    files.cancel(remote: true);
    files.receive('b', offer);
    expect(files.current, isNull);
  });
  test(
    'repair state uses authenticated progress and ignores older updates',
    () async {
      final finish = Completer<bool>();
      platform.setMockMethodCallHandler(documentChannel, (call) async {
        if (call.method == 'saveStream') {
          expect(call.arguments['repair'], true);
          return finish.future;
        }
        return null;
      });
      final offer = invite()..['repair'] = 1;
      files.receive('a', offer);
      final f = files.current!;
      final save = files.start(f);
      Future<void> event(String name, Object value) async {
        await platform.handlePlatformMessage(
          documentChannel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall(name, value)),
          (_) {},
        );
      }

      await event('progress', 1234);
      await event('recovering', true);
      expect(f.recovering, true);
      await event('progress', 1);
      await event('progress', bytes + 1);
      expect(f.done, 1234);
      expect(f.recovering, true);
      await event('recovering', false);
      await event('progress', bytes);
      finish.complete(true);
      await save;
      expect(f.done, bytes);
      expect(f.outcome, 'documentSaved');
      files.receive('a', offer);
      expect(alerts, 1);
    },
  );
  test('rate ignores consent delay and resets when connection drops', () {
    expect(files.stage('b', 'test.mp4', bytes, 'token'), true);
    final f = files.current!;
    f.record(1000, elapsedMs: 59000);
    expect(f.remainingSeconds, isNull);
    f.record(21000, elapsedMs: 60000);
    expect(f.bytesPerSecond, 20000);
    f.setRecovery(true);
    expect(f.remainingSeconds, isNull);
    f.record(22000, elapsedMs: 89000);
    expect(f.bytesPerSecond, 0);
    expect(f.recovering, false);
    f.record(62000, elapsedMs: 90000);
    expect(f.bytesPerSecond, 40000);
    expect(transferTime(59), '59 s');
    expect(transferTime(3601), '1 h 1 min');
    f.record(bytes, elapsedMs: 95000);
    expect(f.remainingSeconds, isNull);
  });
  test(
    'interrupted outgoing stream reports uncertain delivery and never retries on its own',
    () async {
      expect(files.stage('b', 'test.mp4', bytes, 'token'), true);
      final f = files.current!;
      f.record(1000);
      platform.setMockMethodCallHandler(documentChannel, (call) async {
        commands.add(call);
        return false;
      });
      await files.start(f);
      await files.start(f);
      expect(f.outcome, 'streamUnconfirmed');
      expect(commands.where((c) => c.method == 'sendStream'), hasLength(1));
    },
  );
}
