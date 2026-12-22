/// Offline signals only. No DNS, reputation query or URL upload.
enum LinkWarning {
  insecure('guardHttp'),
  international('guardIdn'),
  disguisedHost('guardHost'),
  hiddenCharacters('guardHidden'),
  redirect('guardRedirect'),
  executable('guardExecutable'),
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
  void checkName(String name) {
    final clean = name.trim().split(RegExp(r'[?#;]')).first.trim();
    if (_doubleExtension.hasMatch(clean)) {
      warnings.add(LinkWarning.disguisedDownload);
    } else if (_executable.hasMatch(clean)) {
      warnings.add(LinkWarning.executable);
    }
  }

  try {
    // Limit decoding depth. Inspect only, never follow or resolve a target.
    var raw = uri.toString();
    var path = uri.path;
    for (var i = 0; i < 2; i++) {
      if (_invisible.hasMatch(raw)) warnings.add(LinkWarning.hiddenCharacters);
      checkName(path);
      if (!_encoded.hasMatch(raw)) break;
      raw = Uri.decodeComponent(raw);
      path = Uri.decodeComponent(path);
    }
    if (_invisible.hasMatch(raw)) warnings.add(LinkWarning.hiddenCharacters);
    checkName(path);
    for (final entry in uri.queryParametersAll.entries) {
      final key = entry.key.toLowerCase();
      if (!_destKeys.contains(key) && key != 'filename' && key != 'download') {
        continue;
      }
      for (var value in entry.value) {
        if (_encoded.hasMatch(value)) value = Uri.decodeComponent(value);
        if (key == 'filename' || key == 'download') {
          checkName(value);
          continue;
        }
        final target = Uri.tryParse(value.trim());
        if (target == null) continue;
        if ((target.hasAuthority &&
                (target.host != uri.host || target.userInfo.isNotEmpty)) ||
            (target.hasScheme && target.scheme != 'https')) {
          warnings.add(LinkWarning.redirect);
        }
        checkName(target.path);
      }
    }
  } on FormatException {
    warnings.add(LinkWarning.hiddenCharacters);
  } on ArgumentError {
    warnings.add(LinkWarning.hiddenCharacters);
  }
  if (warnings.contains(LinkWarning.disguisedDownload)) {
    warnings.remove(LinkWarning.executable);
  }
  return warnings;
}

const _destKeys = {
  'url',
  'u',
  'target',
  'next',
  'redirect',
  'redirect_url',
  'redirect_uri',
  'return',
  'returnto',
  'continue',
  'dest',
  'destination',
};
final _encoded = RegExp(r'%[0-9a-fA-F]{2}');
final _executable = RegExp(
  r'\.(?:apk|apks|xapk|exe|msi|scr|cmd|bat|js|jar|ps1|vbs|com|hta)$',
  caseSensitive: false,
);
