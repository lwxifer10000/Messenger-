import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android clears only a clip with our random label, retrying on resume.
Future<void> copySensitive(String value) async {
  if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
    await const MethodChannel(
      'ripplo/mesh',
      JSONMethodCodec(),
    ).invokeMethod<void>('copySensitive', {'text': value});
  } else {
    await Clipboard.setData(ClipboardData(text: value));
  }
}
