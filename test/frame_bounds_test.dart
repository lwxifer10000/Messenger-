import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/crypto/contact_card_codec.dart';

void main() {
  final key = importCallKey(Uint8List(32));
  final id = Uint8List(8);
  test('invalid local roles cannot alias valid frame roles', () async {
    final packet = await sealFrame(key, id, 0, 9, Uint8List(1));
    for (final role in [-256, 256, 512]) {
      await expectLater(
        openFrame(key, id, role, packet),
        throwsA(isA<RipploError>()),
      );
    }
  });
  test('frame header requires an eight-byte call id', () async {
    for (final n in [0, 7, 9, 16]) {
      await expectLater(
        sealFrame(key, Uint8List(n), 1, 0, Uint8List(1)),
        throwsA(isA<RipploError>()),
      );
    }
  });
}
