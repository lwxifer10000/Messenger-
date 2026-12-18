import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/rtc.dart';

void main() {
  final relay = RtcOptions.turn(
    'turns:relay.example.org:443',
    'user',
    'secret',
  ).toStored();
  test('inconsistent relay-only record cannot restore direct calls', () {
    for (final mode in ['direct', 'auto']) {
      expect(
        () => RtcOptions.fromStored({...relay, 'mode': mode}),
        throwsFormatException,
      );
    }
  });
  test('malformed transport flags cannot enable public STUN', () {
    expect(
      () => RtcOptions.fromStored({'mode': 'direct', 'stun': 'false'}),
      throwsFormatException,
    );
  });
  test('legacy TURN records without optional flags still use TLS', () {
    final config = RtcOptions.fromStored({
      'mode': 'turn',
      'user': 'user',
      'password': 'secret',
      'server': 'relay.example.org:443',
    });
    expect(config.relayOnly, isTrue);
    expect(config.plainTurn, isFalse);
  });
}
