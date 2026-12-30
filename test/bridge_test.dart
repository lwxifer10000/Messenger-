import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/util/byte_encoding.dart';

const codec = JSONMethodCodec();
const channel = MethodChannel('ripplo/mesh', codec);
const events = EventChannel('ripplo/mesh/events', codec);

final calls = <MethodCall>[];
Object? Function(MethodCall) handler = (_) => null;

Future<Object?> serve(MethodCall c) async {
  calls.add(c);
  final r = handler(c);
  if (r is Exception) throw r;
  return r;
}

void respond(Object? Function(MethodCall) h) => handler = h;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bridge = MeshBridge();
  final bytes = Uint8List.fromList([1, 2, 250, 255]);
  final enc = b64(bytes);

  setUp(() {
    calls.clear();
    handler = (_) => null;
    messenger.setMockMethodCallHandler(channel, serve);
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Map<String, dynamic> args() =>
      Map<String, dynamic>.from(calls.single.arguments as Map);

  test('212 backup inspection requests verification only and rejects a trial response', () async {
    respond((_) => {'verified': true});
    expect(await bridge.verifyArchive('test'), true);
    expect(calls.single.method, 'backupRestore');
    expect(args(), {'code': 'test', 'verifyOnly': true});
    calls.clear();
    respond((_) => {'trial': 'unrelated'});
    expect(await bridge.verifyArchive('test'), false);
    expect(calls.single.method, 'backupRestore');
  });

  test('229 selective backup requests cannot activate a restore or replace an existing blob', () async {
    const selection = {'identity': 'current', 'peer': 'p', 'id': 'm', 'blob': 'b', 'size': 3};
    respond((_) => {'verified': true, 'sealedBlob': enc});
    final report = await bridge.inspectArchive('code', attachment: selection);
    expect(report['sealedBlob'], enc);
    expect(calls.single.method, 'backupRestore');
    expect(args(), {'code': 'code', 'attachment': selection, 'verifyOnly': true});
    calls.clear();
    respond((_) => {'verified': true, 'trial': 'unrelated'});
    expect(await bridge.inspectArchive('code', attachment: selection), isEmpty);
    calls.clear();
    respond((_) => {'inserted': false});
    expect(await bridge.dbRestoreBlob('b', bytes, 'm', 'p', bytes, null), isFalse);
    expect(calls.single.method, 'dbRestoreBlob');
    expect(args(), {'key': 'b', 'value': enc, 'id': 'm', 'peer': 'p', 'expected': enc});
  });

  test('231 ownership scan pages every chat and rejects a repeated cursor', () async {
    final token = 'A' * 43;
    respond((_) => {
      'rows': [{'key': 'm', 'value': enc}],
      'next': token,
    });
    await expectLater(bridge.recoveryPages().toList(), throwsFormatException);
    expect(calls.map((c) => c.method), ['dbRecoveryPage', 'dbRecoveryPage']);
    expect(calls.first.arguments, isEmpty);
    expect(calls.last.arguments, {'after': token});
  });

  test('231 one archive check and one conditional database write for a selection', () async {
    const selection = {
      'identity': 'current',
      'files': [
        {'id': 'a', 'peer': 'p', 'blob': 'x', 'size': 3},
        {'id': 'b', 'peer': 'q', 'blob': 'y', 'size': 3},
      ],
    };
    respond((_) => {'verified': true, 'sealedBlobs': {'a': enc}});
    final report = await bridge.inspectArchive('code', attachment: selection);
    expect(report['sealedBlobs'], {'a': enc});
    expect(calls.single.method, 'backupRestore');
    expect(args(), {'code': 'code', 'attachment': selection, 'verifyOnly': true});
    calls.clear();
    respond((_) => {'inserted': true});
    expect(await bridge.dbRestoreBlobs([
      (key: 'x', sealed: bytes, id: 'a', peer: 'p', expected: bytes, updated: null),
      (key: 'y', sealed: bytes, id: 'b', peer: 'q', expected: bytes, updated: bytes),
    ]), isTrue);
    expect(calls.single.method, 'dbRestoreBlobs');
    expect(args()['rows'], [
      {'key': 'x', 'value': enc, 'id': 'a', 'peer': 'p', 'expected': enc},
      {'key': 'y', 'value': enc, 'id': 'b', 'peer': 'q', 'expected': enc, 'message': enc},
    ]);
  });

  test('230 file transactions carry the exact preconditions in one bridge call', () async {
    respond((_) => {'inserted': true});
    final updated = Uint8List.fromList([0, 1, 2]);
    expect(await bridge.dbRestoreBlob('b', bytes, 'm', 'p', bytes, updated), isTrue);
    expect(calls.single.method, 'dbRestoreBlob');
    expect(args()['expected'], enc);
    expect(args()['message'], b64(updated));
    calls.clear();
    respond((_) => {'committed': false});
    expect(await bridge.dbXftpIntent('id', 'p', bytes, bytes, 'checkpoint',
        bytes, updated, undo: true), isFalse);
    expect(calls.single.method, 'dbXftpIntent');
    expect(args(), {'id': 'id', 'peer': 'p', 'message': enc, 'marker': enc,
        'key': 'checkpoint', 'previous': enc, 'next': b64(updated), 'undo': true});
  });

  test('212 traffic counters never trigger the multimedia test', () async {
    respond((_) => {'wifi': 42});
    expect(await bridge.deviceCheck(media: false), {'wifi': 42});
    expect(args(), {'media': false});
  });

  test(
    'Signal invitation and session methods keep the two key bundles distinct',
    () async {
      final second = Uint8List.fromList([7, 8]);
      respond((c) => {'card': enc, 'single': b64(second)});
      final pair = await bridge.signalInvite(bytes);
      expect(pair.card, bytes);
      expect(pair.single, second);
      expect(calls.last.method, 'signalInvite');
      respond((c) => {'tag': 'peer'});
      expect(await bridge.signalAccept(bytes, second), 'peer');
      expect(calls.last.arguments, {'card': enc, 'single': b64(second)});
      respond((c) => {'ok': c.method == 'signalValidate'});
      expect(await bridge.signalProtected(bytes), isFalse);
      expect(await bridge.signalValidate(bytes), isTrue);
    },
  );

  test(
    'session upgrade passes only authenticated peer and binary control',
    () async {
      respond((c) => {'step': 'request', 'data': enc});
      final reply = await bridge.signalUpgrade(bytes, 'hint', Uint8List(0));
      expect(calls.single.method, 'signalUpgrade');
      expect(args(), {'ik': enc, 'step': 'hint', 'data': ''});
      expect(reply?.data, bytes);
      expect(reply?.step, 'request');
      respond((c) => <String, Object?>{});
      expect(await bridge.signalUpgrade(bytes, 'offer', bytes), isNull);
      respond((c) => {'ok': c.method == 'signalSingle'});
      expect(await bridge.signalSingle(bytes), isTrue);
    },
  );

  test('flags', () {
    expect(bridge.isNative, isTrue);
    expect(bridge.devCrypto, isFalse);
  });

  test('signal methods encode base64 and decode results', () async {
    respond((c) => {'bundle': enc, 'ik': enc});
    final i = await bridge.signalInit();
    expect(i.bundle, bytes);
    expect(i.ik, bytes);
    expect(calls.single.method, 'signalInit');

    calls.clear();
    respond((c) => {'tag': 'ab'});
    expect(await bridge.signalAddContact(bytes), 'ab');
    expect(calls.single.method, 'signalAddContact');
    expect(args(), {'bundle': enc});

    calls.clear();
    respond((c) => {'payload': enc});
    expect(await bridge.signalSeal('ab', bytes), bytes);
    expect(args(), {'tag': 'ab', 'plaintext': enc});

    calls.clear();
    respond((c) => {'tag': 'cd', 'ik': enc, 'plaintext': enc});
    final o = await bridge.signalOpen(bytes);
    expect(o.tag, 'cd');
    expect(o.ik, bytes);
    expect(o.plaintext, bytes);
    expect(args(), {'payload': enc});

    calls.clear();
    respond((c) => {'mac': enc});
    final other = Uint8List.fromList([9]);
    expect(await bridge.signalProof(bytes, other, other, bytes), bytes);
    expect(args(), {
      'ik': enc,
      'n': b64(other),
      'challengerTag': b64(other),
      'proverTag': enc,
    });

    calls.clear();
    respond((c) => {'digits': '123'});
    expect(await bridge.signalSafetyNumber(bytes), '123');
    expect(args(), {'ik': enc});

    calls.clear();
    respond((c) => null);
    await bridge.signalForget('ab');
    expect(calls.single.method, 'signalForget');
    expect(args(), {'tag': 'ab'});
  });

  test('transport methods', () async {
    respond((c) => {'nodeTag': 'n1'});
    expect(await bridge.start(bytes), 'n1');
    expect(calls.single.method, 'start');
    expect(args(), {
      'selfTag': enc,
      'background': true,
      'nearbyOff': false,
      'directMesh': false,
    });

    calls.clear();
    respond((c) => {'neighbors': 3});
    expect(await bridge.send(bytes), 3);
    expect(args(), {'packet': enc});

    calls.clear();
    respond((c) => null);
    await bridge.sendApp('ff', bytes);
    expect(calls.single.method, 'sendApp');
    expect(args(), {'node': 'ff', 'payload': enc});

    calls.clear();
    respond(
      (c) => {
        'neighbors': [
          {'node': 'a', 'kbps': 5},
        ],
      },
    );
    expect(await bridge.getNeighbors(), [
      {'node': 'a', 'kbps': 5},
    ]);
    expect(calls.single.method, 'getNeighbors');

    calls.clear();
    respond(
      (c) => {
        'transports': [
          {'name': 'ble'},
        ],
      },
    );
    expect(await bridge.getTransports(), [
      {'name': 'ble'},
    ]);
    expect(calls.single.method, 'getTransports');
  });

  test('inbox confirmation sends only the local receipt', () async {
    await bridge.confirmInbox('local-token');
    expect(calls.single.method, 'confirmInbox');
    expect(args(), {'receipt': 'local-token'});
  });

  test('drainInbox maps packets and opened', () async {
    respond(
      (c) => {
        'packets': [
          {'packet': enc, 'from': 'x'},
          {
            'opened': {'a': 1},
          },
        ],
      },
    );
    final r = await bridge.drainInbox();
    expect(calls.single.method, 'drainInbox');
    final p = r[0] as InboxPacket;
    expect(p.packet, bytes);
    expect(p.from, 'x');
    expect((r[1] as InboxOpened).opened, {'a': 1});
  });

  test('fallbacks when the native call fails', () async {
    respond((c) => PlatformException(code: 'unimplemented'));
    expect(await bridge.getDiag(), '');
    expect(await bridge.usbLog('x'), isFalse);
    expect(await bridge.getTransports(), isEmpty);
    expect(await bridge.devConnect('n', 's'), isFalse);
    expect(await bridge.getDeviceInfo(), '');
    expect(await bridge.getBleCaps(), (coded: false, extended: false));
    expect(await bridge.isLocked(), isFalse);
    expect(await bridge.takeOpen(), isNull);
    expect(await bridge.fromPlay(), isFalse);
    expect(await bridge.takeShare(), isNull);
    await bridge.clearDiag();
    await bridge.devDisconnect('n', 'm');
    await bridge.keepAwake(true);
    await bridge.endLockedCall();
    await bridge.stopRing();
  });

  test('success values and encodings of guarded methods', () async {
    respond((c) => {'log': 'abc'});
    expect(await bridge.getDiag(), 'abc');
    respond((c) => {'usb': true});
    expect(await bridge.usbLog('hello'), isTrue);
    expect(calls.last.method, 'usbLog');
    expect(Map.from(calls.last.arguments as Map), {'text': 'hello'});
    respond((c) => {'started': true});
    expect(await bridge.devConnect('n', 's'), isTrue);
    expect(Map.from(calls.last.arguments as Map), {'node': 'n', 'spec': 's'});
    respond((c) => {'text': 'dev'});
    expect(await bridge.getDeviceInfo(), 'dev');
    respond((c) => {'coded': true, 'extended': false});
    expect(await bridge.getBleCaps(), (coded: true, extended: false));
    respond((c) => {'locked': true});
    expect(await bridge.isLocked(), isTrue);
    respond(
      (c) => {
        'open': {'chatId': 'c'},
      },
    );
    expect(await bridge.takeOpen(), {'chatId': 'c'});
    respond((c) => {});
    expect(await bridge.takeOpen(), isNull);
    respond((c) => {'play': true});
    expect(await bridge.fromPlay(), isTrue);
    respond(
      (c) => {
        'share': {'kind': 'text', 'text': 't'},
      },
    );
    expect(await bridge.takeShare(), {'kind': 'text', 'text': 't'});
    respond((c) => null);
    await bridge.devDisconnect('n', 'm');
    expect(calls.last.method, 'devDisconnect');
    expect(Map.from(calls.last.arguments as Map), {'node': 'n', 'medium': 'm'});
    await bridge.keepAwake(true);
    expect(calls.last.method, 'keepAwake');
    expect(Map.from(calls.last.arguments as Map), {'on': true});
    await bridge.endLockedCall();
    expect(calls.last.method, 'endLockedCall');
    await bridge.stopRing();
    expect(calls.last.method, 'stopRing');
    await bridge.clearDiag();
    expect(calls.last.method, 'clearDiag');
  });

  test('missing plugin is swallowed by the three unguarded methods', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await bridge.requestFullScreen();
    await bridge.startRing();
    await bridge.setAutoUpdate(true);
  });

  test('other errors from the three unguarded methods propagate', () async {
    respond((c) => PlatformException(code: 'boom', message: 'bad'));
    await expectLater(
      bridge.startRing(),
      throwsA(isA<MeshError>().having((e) => e.code, 'code', 'boom')),
    );
    await expectLater(bridge.requestFullScreen(), throwsA(isA<MeshError>()));
    await expectLater(bridge.setAutoUpdate(false), throwsA(isA<MeshError>()));
  });

  test('plain methods and their params', () async {
    respond((c) => null);
    await bridge.requestFullScreen();
    await bridge.startRing();
    await bridge.setAutoUpdate(true);
    await bridge.requestBatteryExemption();
    await bridge.installUpdate('https://x', 'ab', true);
    await bridge.setSecure(true);
    await bridge.backupDisable();
    expect(calls.map((c) => c.method), [
      'requestFullScreen',
      'startRing',
      'setAutoUpdate',
      'requestBatteryExemption',
      'installUpdate',
      'setSecure',
      'backupDisable',
    ]);
    expect(Map.from(calls[2].arguments as Map), {'enabled': true});
    expect(Map.from(calls[4].arguments as Map), {
      'url': 'https://x',
      'sha256': 'ab',
      'prompt': true,
    });
    expect(Map.from(calls[5].arguments as Map), {'on': true});
  });

  test('misc results', () async {
    respond((c) => {'key': enc});
    final k = await bridge.getDbKey();
    expect(k.key, bytes);
    expect(k.insecure, false);
    respond((c) => {'sha256': 'aa'});
    expect(await bridge.selfHash(), 'aa');
    respond((c) => {'sha256': null});
    expect(await bridge.selfHash(), isNull);
    respond((c) => {'bluetooth': 'granted', 'wifi': 'prompt'});
    expect(await bridge.checkPermissions(), {
      'bluetooth': 'granted',
      'wifi': 'prompt',
    });
    expect(await bridge.requestPermissions(), {
      'bluetooth': 'granted',
      'wifi': 'prompt',
    });
    respond((c) => {'biometric': true, 'deviceCredential': false});
    expect(await bridge.authAvailable(), (
      biometric: true,
      deviceCredential: false,
    ));
    respond((c) => {'ok': true});
    expect(await bridge.authenticate('why'), isTrue);
    expect(Map.from(calls.last.arguments as Map), {'reason': 'why'});
    respond((c) => null);
    await bridge.notify('t', 'b', 'chat');
    expect(calls.last.method, 'notify');
    expect(Map.from(calls.last.arguments as Map), {
      'title': 't',
      'body': 'b',
      'chatId': 'chat',
    });
    await bridge.notify('t', 'b', null);
    expect(Map.from(calls.last.arguments as Map), {'title': 't', 'body': 'b'});
  });

  test('db methods', () async {
    respond((c) => null);
    await bridge.dbPut('s', 'k', 'i', bytes);
    expect(calls.last.method, 'dbPut');
    expect(Map.from(calls.last.arguments as Map), {
      'store': 's',
      'key': 'k',
      'idx': 'i',
      'value': enc,
    });
    await bridge.dbPut('s', 'k', null, bytes);
    expect(Map.from(calls.last.arguments as Map), {
      'store': 's',
      'key': 'k',
      'value': enc,
    });
    await bridge.dbDel('s', 'k');
    expect(calls.last.method, 'dbDel');
    expect(Map.from(calls.last.arguments as Map), {'store': 's', 'key': 'k'});

    respond((c) => {'value': enc});
    expect(await bridge.dbGet('s', 'k'), bytes);
    respond((c) => {'value': null});
    expect(await bridge.dbGet('s', 'k'), isNull);

    for (final present in [true, false]) {
      respond((c) => {'found': present});
      expect(await bridge.dbHas('blobs', 'photo'), present);
      expect(calls.last.method, 'dbHas');
      expect(Map.from(calls.last.arguments as Map), {
        'store': 'blobs',
        'key': 'photo',
      });
    }
    respond(
      (c) => {
        'keys': ['a', 'b'],
      },
    );
    expect(await bridge.dbKeys('s', prefix: 'p'), ['a', 'b']);
    expect(Map.from(calls.last.arguments as Map), {
      'store': 's',
      'prefix': 'p',
    });
    await bridge.dbKeys('s');
    expect(Map.from(calls.last.arguments as Map), {'store': 's'});

    respond(
      (c) => {
        'rows': [
          {'key': 'a', 'value': enc},
        ],
      },
    );
    var all = await bridge.dbAll('s');
    expect(all.single.$1, 'a');
    expect(all.single.$2, bytes);
    expect(calls.last.method, 'dbAll');
    all = await bridge.dbByIdx('s', 'i');
    expect(all.single.$1, 'a');
    expect(all.single.$2, bytes);
    expect(calls.last.method, 'dbByIdx');
    expect(Map.from(calls.last.arguments as Map), {'store': 's', 'idx': 'i'});
  });

  test('backup methods', () async {
    respond((c) => {'enabled': true, 'lastAt': 1, 'folder': null});
    expect(await bridge.backupStatus(), {
      'enabled': true,
      'lastAt': 1,
      'folder': null,
    });
    respond((c) => {});
    await bridge.secureRecovery(true);
    expect(calls.last.method, 'secureRecovery');
    expect(calls.last.arguments, {'on': true});
    await bridge.copyRecovery('12345' * 6);
    expect(calls.last.method, 'copyRecovery');
    expect(calls.last.arguments, {'code': '12345' * 6});
    respond((c) => {'code': 'abc'});
    expect(await bridge.backupEnable(), 'abc');
    expect(await bridge.backupShowCode(), 'abc');
    respond((c) => {'folder': 'f'});
    expect(await bridge.backupChooseFolder(), 'f');
    respond((c) => {'ok': true, 'name': 'n', 'size': 3});
    expect(await bridge.backupCreate('now', {'a': 1}), {
      'ok': true,
      'name': 'n',
      'size': 3,
    });
    expect(calls.last.method, 'backupCreate');
    expect(Map.from(calls.last.arguments as Map), {
      'mode': 'now',
      'meta': {'a': 1},
    });
    respond((c) => {'meta': {}});
    expect(await bridge.backupRestore('code'), {'meta': {}});
    expect(Map.from(calls.last.arguments as Map), {'code': 'code'});
  });

  test('errors become MeshError with details', () async {
    respond(
      (c) => PlatformException(
        code: 'untrusted_identity',
        message: 'm',
        details: {'tag': 'ab'},
      ),
    );
    await expectLater(
      bridge.signalSeal('ab', bytes),
      throwsA(
        isA<MeshError>()
            .having((e) => e.code, 'code', 'untrusted_identity')
            .having((e) => e.data, 'data', {'tag': 'ab'}),
      ),
    );
  });

  test('events', () async {
    final got = <Map<String, Object?>>[];
    final neighbors = <Map<String, Object?>>[];
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (a, s) => sink = s),
    );
    final off = bridge.on('packet', got.add);
    bridge.on('neighbor', neighbors.add);
    await Future<void>.delayed(Duration.zero);
    sink.success({
      'event': 'packet',
      'data': {'packet': enc, 'from': 'x'},
    });
    sink.success({
      'event': 'neighbor',
      'data': {'node': 'n', 'up': true, 'medium': 'ble', 'kbps': 5.5},
    });
    sink.success({'event': 'open', 'data': {}});
    await Future<void>.delayed(Duration.zero);
    expect(got.single['packet'], bytes);
    expect(got.single['from'], 'x');
    expect(neighbors.single, {
      'node': 'n',
      'up': true,
      'medium': 'ble',
      'kbps': 5.5,
    });
    off();
    sink.success({
      'event': 'packet',
      'data': {'packet': enc, 'from': 'y'},
    });
    await Future<void>.delayed(Duration.zero);
    expect(got.length, 1);
  });
}
