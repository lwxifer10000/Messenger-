import 'dart:convert';
import 'dart:typed_data';

/// Local triage only. Never executes, expands, uploads or opens an attachment.
enum FileFinding {
  executable,
  disguised,
  active,
  uninspected,
  unsafeArchive;

  bool get quarantine => this == unsafeArchive || this == disguised;
}

final _executable = RegExp(
  r'\.(apk|apks|xapk|exe|dll|msi|scr|cmd|bat|js|jar|ps1|vbs|com|hta|sh|dex|so)$',
  caseSensitive: false,
);
final _double = RegExp(
  r'\.(pdf|docx?|xlsx?|txt|jpe?g|png|mp4|zip)\s*\.',
  caseSensitive: false,
);
final _bidi = RegExp(r'[\u202a-\u202e\u2066-\u2069]');
final _macro = RegExp(r'\.(docm|xlsm|pptm|dotm|xlam)$', caseSensitive: false);

FileFinding? inspectFileName(String name) {
  final leaf = name.trim().split(RegExp(r'[/\\]')).last;
  if (_bidi.hasMatch(leaf)) return FileFinding.disguised;
  if (_executable.hasMatch(leaf)) {
    return _double.hasMatch(leaf)
        ? FileFinding.disguised
        : FileFinding.executable;
  }
  if (_macro.hasMatch(leaf)) return FileFinding.active;
  return null;
}

FileFinding? inspectFile(String name, Uint8List bytes) {
  final finding = inspectFileName(name);
  if (finding == FileFinding.disguised) return finding;
  final ext = name.toLowerCase().split('.').last;
  bool starts(List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  if (starts([77, 90]) ||
      starts([127, 69, 76, 70]) ||
      starts([100, 101, 120, 10]) ||
      starts([35, 33])) {
    return finding == FileFinding.executable || ext == 'bin'
        ? FileFinding.executable
        : FileFinding.disguised;
  }
  if (starts([80, 75, 3, 4]) || starts([80, 75, 5, 6])) {
    final zip = _directory(bytes);
    if (zip == FileFinding.unsafeArchive) return zip;
    if ({'pdf', 'jpg', 'png', 'jpeg', 'txt'}.contains(ext)) {
      return FileFinding.disguised;
    }
    return finding ?? zip ?? FileFinding.uninspected;
  }
  if (finding != null) return finding;
  if (starts([37, 80, 68, 70, 45])) {
    final prefix = latin1.decoder.convert(
      bytes,
      0,
      bytes.length.clamp(0, 262144),
    );
    if (RegExp(
      r'/(JavaScript|JS|Launch|EmbeddedFile|OpenAction|RichMedia)\b',
    ).hasMatch(prefix)) {
      return FileFinding.active;
    }
    return FileFinding.uninspected;
  }
  if ({
    'pdf',
    'zip',
    'docx',
    'xlsx',
    'pptx',
    'epub',
    '7z',
    'rar',
    'doc',
    'xls',
    'html',
    'svg',
    'bin',
    'gz',
    'tar',
  }.contains(ext)) {
    return FileFinding.uninspected;
  }
  if ((ext == 'png' && !starts([137, 80, 78, 71, 13, 10, 26, 10])) ||
      (const {'jpg', 'jpeg'}.contains(ext) && !starts([255, 216, 255]))) {
    return FileFinding.disguised;
  }
  return null;
}

// Inspect only bounded metadata, never decompress. Unsupported ZIP64, encrypted
// and multipart archives cannot be classified by this scanner.
FileFinding? _directory(Uint8List bytes) {
  final b = ByteData.sublistView(bytes);
  int u16(int n) => b.getUint16(n, Endian.little);
  int u32(int n) => b.getUint32(n, Endian.little);
  var end = bytes.length - 22;
  final low = end - 65535;
  while (end >= 0 && end >= low) {
    if (u32(end) == 0x06054b50 && end + 22 + u16(end + 20) == bytes.length) {
      break;
    }
    end--;
  }
  if (end < 0 ||
      end < low ||
      u32(end + 4) != 0 ||
      u16(end + 8) != u16(end + 10)) {
    return FileFinding.uninspected;
  }
  final count = u16(end + 10);
  var cursor = u32(end + 16);
  if (count == 65535 || cursor + u32(end + 12) != end) {
    return FileFinding.uninspected;
  }
  if (count > 2048 || end - cursor > 2097152) return FileFinding.unsafeArchive;
  var total = 0;
  FileFinding? risk;
  for (var i = 0; i < count; i++) {
    if (cursor + 46 > end || u32(cursor) != 0x02014b50) {
      return FileFinding.uninspected;
    }
    final packed = u32(cursor + 20),
        size = u32(cursor + 24),
        len = u16(cursor + 28);
    final start = cursor + 46,
        next = start + len + u16(cursor + 30) + u16(cursor + 32);
    if (len > 1024 || next > end || len == 0) return FileFinding.unsafeArchive;
    final name = latin1.decoder
        .convert(bytes, start, start + len)
        .replaceAll('\\', '/')
        .toLowerCase();
    total += size;
    if (name.contains('\x00') ||
        name.startsWith('/') ||
        name.split('/').contains('..') ||
        RegExp(r'^[a-z]:').hasMatch(name) ||
        total > 256 * 1024 * 1024 ||
        (size > 1048576 && size > packed * 200)) {
      return FileFinding.unsafeArchive;
    }
    final local = u32(cursor + 42);
    if (local + 30 > u32(end + 16) ||
        u32(local) != 0x04034b50 ||
        u16(local + 26) != len ||
        local + 30 + len + u16(local + 28) + packed > u32(end + 16)) {
      return FileFinding.unsafeArchive;
    }
    for (var j = 0; j < len; j++) {
      if (bytes[local + 30 + j] != bytes[start + j]) {
        return FileFinding.unsafeArchive;
      }
    }
    if (name.endsWith('vbaproject.bin') ||
        name.contains('/activex/') ||
        _executable.hasMatch(name)) {
      risk = FileFinding.active;
    }
    cursor = next;
  }
  return cursor == end ? risk : FileFinding.uninspected;
}
