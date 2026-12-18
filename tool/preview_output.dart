import 'dart:io';

// Test runs must not replace the historical screenshots in docs/.
File previewOutput(String filename) {
  final override = Platform.environment['MESSENGER_PREVIEW_DIR'];
  final dir = Directory(
    override == null || override.isEmpty ? 'build/previews' : override,
  )..createSync(recursive: true);
  return File('${dir.path}/$filename');
}
