import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/private_routes.dart';
import '../tool/private_routes/laboratory_routes.dart';

void main() {
  final root = 'mr1/${'0' * 64}/${'1' * 64}/';
  test('only explicit unique transports and pinned loopback pairing', () {
    for (final name in [
      '',
      'briar,briar',
      'tor',
      'https://relay.example',
      'nostr,',
      'SESSION',
    ]) {
      expect(() => LaboratoryRoutes.parse('$root$name'), throwsFormatException);
    }
    for (final code in [
      'mr1/a/b/session',
      'mr2/${'a' * 64}/${'a' * 64}/session',
    ]) {
      expect(() => LaboratoryRoutes.parse(code), throwsFormatException);
    }
  });
  test(
    'no traffic on revoked consent, oversized frames or after close',
    () async {
      final link = LaboratoryRoutes.parse('${root}nostr,session,briar');
      expect(link.routes, PrivateRoute.values);
      expect(link.sameMailbox(LaboratoryRoutes.parse('${root}briar')), isTrue);
      expect(await link.submit(Uint8List(14001), () => true), isNull);
      expect(await link.submit(Uint8List(4), () => false), isNull);
      expect(link.beginPoll(false), isTrue);
      expect(link.beginPoll(false), isFalse);
      link.close();
      expect(await link.submit(Uint8List(4), () => true), isNull);
      expect(link.beginPoll(false), isFalse);
    },
  );
}
