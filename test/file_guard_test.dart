import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/file_guard.dart';

Uint8List archive(String name, {int size = 0}) {
  final label = utf8.encode(name);
  final local = 30 + label.length;
  final end = local + 46 + label.length;
  final bytes = Uint8List(end + 22);
  final view = ByteData.sublistView(bytes);
  void u16(int at, int n) => view.setUint16(at, n, Endian.little);
  void u32(int at, int n) => view.setUint32(at, n, Endian.little);
  u32(0, 0x04034b50);
  u16(26, label.length);
  bytes.setAll(30, label);
  u32(local, 0x02014b50);
  u32(local + 24, size);
  u16(local + 28, label.length);
  bytes.setAll(local + 46, label);
  u32(end, 0x06054b50);
  u16(end + 8, 1);
  u16(end + 10, 1);
  u32(end + 12, end - local);
  u32(end + 16, local);
  return bytes;
}

void main() {
  test('check labels and bytes independently', () {
    expect(inspectFileName('invoice.PDF.APK'), FileFinding.disguised);
    expect(inspectFileName('ab\u202egpj.exe'), FileFinding.disguised);
    expect(inspectFile('a.pdf', utf8.encode('MZ')), FileFinding.disguised);
    expect(
      inspectFile('a.pdf', utf8.encode('%PDF-1.6 /OpenAction')),
      FileFinding.active,
    );
    expect(inspectFile('a.txt', utf8.encode('Bună!')), isNull);
    expect(
      inspectFile('a.apk', archive('classes.dex')),
      FileFinding.executable,
    );
  });
  test('bounded archive metadata, no expansion or extraction', () {
    expect(
      inspectFile('a.docx', archive('word/vbaProject.bin')),
      FileFinding.active,
    );
    expect(
      inspectFile('a.zip', archive('../notes.txt')),
      FileFinding.unsafeArchive,
    );
    expect(
      inspectFile('a.zip', archive('a', size: 500000000)),
      FileFinding.unsafeArchive,
    );
    expect(
      inspectFile('a.zip', archive('a')..[30] = 98),
      FileFinding.unsafeArchive,
    );
    expect(inspectFile('a.zip', archive('notes.txt')), FileFinding.uninspected);
  });
  test(
    'truncated and mutated directories cannot signal a clean file or crash',
    () {
      final original = archive('word/document.xml');
      for (int n = 0; n < original.length; n++) {
        expect(
          inspectFile('test.zip', Uint8List.sublistView(original, 0, n)),
          isNotNull,
        );
      }
      final random = Random(87);
      for (int i = 0; i < 2000; i++) {
        final bytes = Uint8List.fromList(original);
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        expect(inspectFile('test.zip', bytes), isNotNull);
      }
    },
  );
}
