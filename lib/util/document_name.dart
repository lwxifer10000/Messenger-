/// Treat names supplied by a provider or peer as labels, never local paths.
String documentName(Object? value) {
  if (value is! String) return 'attachment.bin';
  final leaf = value.replaceAll('\\', '/').split('/').last;
  final cleaned = leaf
      .replaceAll(
        RegExp(
          r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]',
        ),
        '',
      )
      .replaceAll(RegExp(r'[<>:"|?*]'), '_')
      .trim()
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (cleaned.isEmpty) return 'attachment.bin';
  if (cleaned.runes.length <= 96) return cleaned;
  return '${String.fromCharCodes(cleaned.runes.take(72))}…${String.fromCharCodes(cleaned.runes.toList().reversed.take(20).toList().reversed)}';
}
