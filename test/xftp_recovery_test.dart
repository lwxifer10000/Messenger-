import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';

class _Transport implements SimplexTransport {
  final calls = <String>[];
  List<Map> Function(int) page = (_) => [];
  int reads = 0;
  bool recorded = false;

  @override
  Future<bool> drain() async => false;

  @override
  Future<Map> command(String command) async {
    calls.add(command);
    if (command.startsWith('/_send ')) {
      expect(recorded, isTrue);
      throw TimeoutException('lost reply');
    }
    expect(command.startsWith('/_get chat @3 '), isTrue);
    return {
      'result': {
        'type': 'apiChat',
        'chat': {'chatItems': page(++reads)},
      },
    };
  }
}

void main() {
  final name = '${'b' * 32}.mxf';
  const caption = 'X1.test';
  final size = xftpWireSize(64);
  late SimplexChat client;
  late _Transport sdk;
  late Directory folder;

  setUp(() async {
    sdk = _Transport();
    folder = await Directory.systemTemp.createTemp('xftp-recovery-');
    addTearDown(() => folder.delete(recursive: true));
    await File('${folder.path}/$name').writeAsBytes(List.filled(size, 0));
    client = SimplexChat(sdk, filesFolder: folder.path)
      ..running = true
      ..filesReady = true;
  });

  Map item(int id, {bool outgoing = true, String? text, int? length,
      String? fileName}) => {
    'meta': {'itemId': id},
    'content': {
      'type': outgoing ? 'sndMsgContent' : 'rcvMsgContent',
      'msgContent': {'type': 'file', 'text': text ?? caption},
    },
    'file': {
      'fileProtocol': 'xftp',
      'fileId': 9,
      'fileSize': length ?? size,
      'fileName': fileName ?? name,
      'fileStatus': {'type': outgoing ? 'sndComplete' : 'rcvComplete'},
    },
  };

  Future<SxFile?> recover({bool Function()? current}) => client.findSentFile(
    3, name, size,
    matchesCaption: (text) => text == caption,
    current: current ?? () => true,
  );

  test('227 XFTP failed durable intent prevents native submission', () async {
    await expectLater(
      client.sendFile(3, name, caption,
          beforeSubmit: () async => throw StateError('disk')),
      throwsStateError,
    );
    expect(sdk.calls, isEmpty);
  });

  test('227 XFTP lost reply recovers only the original outgoing item', () async {
    await expectLater(
      client.sendFile(3, name, caption, beforeSubmit: () async {
        expect(sdk.calls, isEmpty);
        sdk.recorded = true;
      }),
      throwsA(isA<TimeoutException>()),
    );
    sdk.page = (_) => [
      item(1),
      item(2, outgoing: false),
      item(3, length: size + 1),
      item(4, text: 'X1.different'),
      item(5, fileName: '${'a' * 32}.mxf'),
    ];
    expect((await recover())?.item, 1);
    expect(sdk.calls, hasLength(2));
    expect(sdk.calls.last, '/_get chat @3 count=100');
  });

  test('227 XFTP status scans are bounded and never send a second file', () async {
    sdk.page = (n) => [
      for (var i = 1; i <= 100; i++) item(500 - n * 100 + i, outgoing: false),
    ];
    expect(await recover(), isNull);
    expect(sdk.calls, [
      '/_get chat @3 count=100',
      '/_get chat @3 before=401 count=100',
      '/_get chat @3 before=301 count=100',
    ]);
  });

  test('228 XFTP continues a bounded search beyond 300 without resending', () async {
    sdk.page = (n) => n == 4 ? [item(200)] : [
      for (var i = 1; i <= 100; i++) item(500 - n * 100 + i, outgoing: false),
    ];
    int? cursor;
    Future<SxFile?> scan() => client.findSentFile(
      3, name, size,
      matchesCaption: (text) => text == caption,
      current: () => true,
      before: cursor,
      continueBefore: (next) => cursor = next,
    );
    expect(await scan(), isNull);
    expect(cursor, 201);
    expect(sdk.calls, hasLength(3));
    expect((await scan())?.item, 200);
    expect(sdk.calls.last, '/_get chat @3 before=201 count=100');
    expect(sdk.calls.every((call) => call.startsWith('/_get chat @3 ')), isTrue);
  });

  test('228 XFTP non-advancing page cannot pin the history cursor', () async {
    sdk.page = (_) => [for (var i = 1; i <= 100; i++) item(i, outgoing: false)];
    expect(await client.findSentFile(
      3, name, size, before: 1,
      matchesCaption: (_) => false,
      current: () => true,
      continueBefore: (_) => fail('cursor did not move'),
    ), isNull);
    expect(sdk.calls, hasLength(1));
  });

  test('227 XFTP late result after profile change is ignored', () async {
    var active = true;
    sdk.page = (_) {
      active = false;
      return [item(1)];
    };
    expect(await recover(current: () => active), isNull);
    expect(await recover(current: () => active), isNull);
    expect(sdk.reads, 1);
  });
}
