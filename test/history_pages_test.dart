import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';

class _Tracker extends Vault {
  _Tracker() : super(List.filled(32, 7));
  int opened = 0;
  @override
  Future<Uint8List> open(Uint8List sealed, Uint8List aad) async {
    final result = await super.open(sealed, aad);
    opened++;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ripplo/history-test', JSONMethodCodec());
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Tracker vault;
  late Db db;
  final token = 'B' * 43;
  Future<Map<String, String>> row(String id, int ts) async {
    final plain = utf8.encode(jsonEncode({'id': id, 'chatId': 'c', 'ts': ts}));
    return {
      'key': id,
      'value': base64.encode(
        await vault.seal(plain, utf8.encode('messages/$id')),
      ),
    };
  }

  setUp(() {
    vault = _Tracker();
    db = Db(NativeRawStore(MeshBridge(channel: channel)), vault);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await db.close();
  });

  test(
    'consume each encrypted page before requesting more and preserve Android tie order',
    () async {
      final pages = [
        {
          'rows': [await row('z', 1), await row('t', 0)],
          'next': token,
        },
        {
          'rows': [await row('a', 1)],
        },
      ];
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'dbByIdx');
        expect((call.arguments as Map)['idx'], 'c');
        if (calls > 0) {
          expect(vault.opened, 2);
          expect((call.arguments as Map)['after'], token);
        }
        return pages[calls++];
      });
      final messages = await db.msgs('c');
      expect(messages.map((m) => m['id']), ['t', 'a', 'z']);
      expect(calls, 2);
    },
  );
  test(
    'invalid history cursor never returns a truncated conversation',
    () async {
      final r = await row('a', 1);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'rows': [r],
          'next': 'short',
        },
      );
      await expectLater(db.msgs('c'), throwsFormatException);
    },
  );
  test(
    'non-advancing continuation fails without looping or returning partial rows',
    () async {
      var calls = 0;
      final r = await row('x', 1);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (++calls > 2) throw StateError('unexpected retry');
        return {
          'rows': [r],
          'next': token,
        };
      });
      await expectLater(db.msgs('c'), throwsFormatException);
      expect(calls, 2);
    },
  );
  test('tampering on the second page fails the entire read', () async {
    final r = await row('x', 1);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => (call.arguments as Map)['after'] == null
          ? {
              'rows': [r],
              'next': token,
            }
          : {
              'rows': [
                {...r, 'key': 'y'},
              ],
            },
    );
    await expectLater(db.msgs('c'), throwsA(anything));
  });
}
