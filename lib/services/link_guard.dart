/// Offline signals only. No DNS, reputation query or URL upload.
enum LinkWarning {
  insecure('guardHttp'),
  international('guardIdn'),
  disguisedHost('guardHost'),
  hiddenCharacters('guardHidden'),
  disguisedDownload('guardDownload');

  const LinkWarning(this.label);
  final String label;
}

final _invisible = RegExp(
  r'[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]',
);
final _doubleExtension = RegExp(
  r'\.(?:pdf|docx?|xlsx?|jpe?g|png|mp[34]|txt|epub)\s*\.(?:apk|exe|msi|scr|cmd|bat|js|jar)$',
  caseSensitive: false,
);

Set<LinkWarning> inspectChatLink(Uri uri) {
  final warnings = <LinkWarning>{};
  if (uri.scheme != 'https') warnings.add(LinkWarning.insecure);
  final labels = uri.host.split('.');
  if (labels.any((s) => s.startsWith('xn--'))) {
    warnings.add(LinkWarning.international);
  }
  // An embedded service name before the destination is only a warning.
  for (final constHost in const [
    'youtube.com',
    'youtu.be',
    'tiktok.com',
    'facebook.com',
    'google.com',
    'paypal.com',
    'github.com',
  ]) {
    if ('.${uri.host}'.contains('.$constHost.') &&
        !uri.host.endsWith('.$constHost')) {
      warnings.add(LinkWarning.disguisedHost);
    }
  }
  try {
    if (_invisible.hasMatch(Uri.decodeComponent(uri.toString()))) {
      warnings.add(LinkWarning.hiddenCharacters);
    }
    final name = uri.pathSegments.lastOrNull;
    if (name != null && _doubleExtension.hasMatch(name.trim())) {
      warnings.add(LinkWarning.disguisedDownload);
    }
  } on FormatException {
    warnings.add(LinkWarning.hiddenCharacters);
  }
  return warnings;
}
