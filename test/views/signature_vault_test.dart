import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('retired vault and recording controls are absent from production', () {
    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in sources) {
      final code = file.readAsStringSync();
      for (final word in [
        'Secure Vault',
        'Înregistrări private',
        'Private recordings',
        'Importă în seif',
        'Import to vault',
        'showPrivateVault',
        'requestRecording(',
        'class CallArchive',
        'class PrivateVault',
        'VaultPreview(',
      ]) {
        expect(code, isNot(contains(word)), reason: file.path);
      }
    }
  });
}
