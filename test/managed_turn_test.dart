import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/managed_turn.dart';
import 'package:ripplo/simplex/rtc.dart';

void main() {
  const url = 'https://calls.example.org/v1/turn';
  final valid = {
    'username': 'guest',
    'credential': 'pass',
    'ttl': 14400,
    'urls': ['stun:ignored.invalid'],
  };
  test(
    'the application requests a short-lived lease only when needed',
    () async {
      int count = 0;
      final config = RtcOptions.managed(
        ManagedTurn(
          url,
          request: (uri) async {
            count++;
            expect(uri.toString(), url);
            return valid;
          },
        ),
      );
      expect(count, 0);
      expect(config.toStored, throwsStateError);
      final values = await Future.wait([config.resolve(), config.resolve()]);
      expect(count, 1);
      expect(values.first, {
        'server': 'turn.cloudflare.com:443',
        'user': 'guest',
        'password': 'pass',
        'relayOnly': true,
      });
      config.clearLease();
      await config.resolve();
      expect(count, 2);
      config.clearLease();
    },
  );
  test('a malformed response fails closed and the next call retries', () async {
    int count = 0;
    final broker = ManagedTurn(
      url,
      request: (_) async => count++ == 0 ? {'ttl': 14400} : valid,
    );
    await expectLater(broker.resolve(), throwsStateError);
    expect((await broker.resolve())['relayOnly'], true);
    broker.clear();
  });
  test('only HTTPS endpoints without embedded secrets are accepted', () {
    for (final value in [
      '',
      'http://example.org/v1/turn',
      'https://user@example.org/v1/turn',
      'https://example.org/v1/turn?key=x',
    ]) {
      expect(ManagedTurn.validEndpoint(value), false);
    }
  });
}
