import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/direct_document.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/ui/components/chat_document.dart';
import 'package:ripplo/util/byte_encoding.dart' show b64;

void main() {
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
    expect(signals.single.containsKey('token'), isFalse);
    expect(f.outcome, 'status_delivered');
  });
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
    expect(commands.single.method, 'saveStream');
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
        options: (_) => const RtcOptions.direct(),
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
}
