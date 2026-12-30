import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/simplex/chat.dart';

void main() {
  test('228 X1 stays in bounds, including the last byte of a multipart file', () {
    expect(XftpPart.countFor(xftpLimit), 1);
    expect(() => XftpPart.first('a', xftpLimit), throwsA(isA<SxException>()));
    expect(() => XftpPart.first('a', XftpPart.maxSize + 1),
        throwsA(isA<SxException>()));
    for (final total in [
      xftpLimit + 1,
      XftpPart.bytes * 2,
      XftpPart.bytes * 2 + 1,
      XftpPart.maxSize,
    ]) {
      final first = XftpPart.first('../${'🚲' * 110}.zip', total);
      final ids = <String>{};
      final labels = <String>{};
      var next = 0;
      for (var i = 0; i < first.count; i++) {
        final part = first.at(i);
        expect(part.offset, next);
        expect(part.size, inInclusiveRange(1, xftpLimit));
        expect(xftpWireSize(part.size), lessThan(1000000000));
        expect(part.label, isNot(contains('/')));
        expect(part.label.length, lessThanOrEqualTo(200));
        expect(part.label, endsWith('-of-${first.count.toString().padLeft(2, '0')}'));
        expect(ids.add(part.id), isTrue);
        expect(labels.add(part.label), isTrue);
        expect(xftpId.hasMatch(part.id), isTrue);
        expect(XftpPart.parse(part.metadata, part.id, part.label, part.size)?.index, i);
        next += part.size;
      }
      expect(next, total);
      expect(() => first.at(first.count), throwsRangeError);
    }
  });

  test('228 X1 membership rejects mixed peers, missing and reordered parts', () {
    final first = XftpPart.first('a.zip', xftpLimit + 1);
    final second = first.at(1);
    final another = XftpPart.first('a.zip', xftpLimit + 1);
    final row = {
      'chatId': 'peer', 'from': 'peer', 'id': 'peer.${first.id}',
      'deliveryRoute': 'xftp', 'xfKey': 'key', 'xfSaved': true,
      'att': {'name': first.label, 'size': first.size},
      'xfPart': first.metadata,
    };
    expect(first.matchesRow(row, 'peer', false), isTrue);
    expect(first.matchesRow(row, 'peer', true), isFalse);
    expect(first.matchesRow(row, 'other', false), isFalse);
    expect(first.matchesRow({...row, 'xfSaved': false}, 'peer', false), isFalse);
    expect(first.matchesRow({...row, 'attachmentMissing': true}, 'peer', false), isFalse);
    expect(first.matchesRow({...row, 'xfPart': another.metadata}, 'peer', false), isFalse);
    expect(second.matchesRow(row, 'peer', false), isFalse);
    expect(XftpPart.parse(second.metadata, first.id, first.label, first.size), isNull);
    expect(XftpPart.parse(first.metadata, first.id, first.label, first.size - 1), isNull);
    expect(XftpPart.parse({...first.metadata, 'total': XftpPart.maxSize + 1},
        first.id, first.label, first.size), isNull);
    expect(XftpPart.parse({...first.metadata, 'index': -1},
        first.id, first.label, first.size), isNull);
  });

  testWidgets('228 pause prevents new work, resume advances exactly once', (tester) async {
    var started = 0;
    final queue = XftpQueue(3, () => true, () => started++);
    await queue.startNext();
    queue.paused = true;
    final second = queue.startNext();
    await tester.pump(const Duration(seconds: 2));
    expect(started, 1);
    queue.paused = false;
    await tester.pump();
    await second;
    expect(started, 2);
    queue.paused = true;
    final cancelled = expectLater(queue.startNext(), throwsA(isA<SxException>()));
    queue.stop();
    await tester.pump();
    await cancelled;
    expect(started, 2);
  });
}
