import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/private_routes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('messenger/nativeRoutes');
  final binary =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final slot = 'a' * 64, own = 'b' * 64, peer = 'c' * 64;
  final calls = <MethodCall>[];
  final frame = Uint8List.fromList([1, 4, 7]);
  setUp(() {
    calls.clear();
    binary.setMockMethodCallHandler(channel, (message) async {
      calls.add(message);
      return switch (message.method) {
        'public' => own,
        'open' => 'handle',
        'read' => [frame],
        'close' => null,
        _ => true,
      };
    });
  });
  tearDown(() => binary.setMockMethodCallHandler(channel, null));
  test('native mailbox does not contact unknown endpoints or itself', () async {
    for (final url in [
      'http://example.org',
      'ws://example.org',
      'wss://user@host',
      'wss://host?q=token',
      'wss://host#fragment',
    ]) {
      await expectLater(
        NativeNostr.open(slot, own, url, peer, false),
        throwsFormatException,
      );
    }
    await expectLater(
      NativeNostr.open(slot, own, 'wss://relay.invalid', own, true),
      throwsFormatException,
    );
    expect(calls, isEmpty);
  });
  test(
    'opaque native handle, deferred inbox, consumed inbox, revocation',
    () async {
      expect(await NativeNostr.publicKey(slot), own);
      final route = await NativeNostr.open(
        slot,
        own,
        'wss://relay.invalid',
        peer,
        false,
      );
      expect(calls.last.arguments['auth'], isFalse);
      expect(await route.submit(frame, () => true), PrivateRoute.nostr);
      expect(calls.last.arguments, {'frame': frame, 'handle': 'handle'});
      await route.read(PrivateRoute.nostr, () => true, (data) async => false);
      expect(calls.last.method, 'defer');
      await route.read(PrivateRoute.nostr, () => true, (data) async {
        expect(data, frame);
        return true;
      });
      expect(calls.last.method, 'consume');
      expect(calls.last.arguments['digest'], hasLength(64));
      route.close();
      expect(await route.submit(frame, () => true), isNull);
      expect(calls.last.method, 'close');
    },
  );
}
