import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/xftp_receipt.dart';

void main() {
  test('a failed verified-file commit cannot enqueue a receipt', () async {
    final row = <String, Object?>{'xfDownloading': true};
    var sent = false;
    await expectLater(
      commitVerifiedXftp(
        row,
        persist: () async => throw StateError('disk'),
        enqueue: () async {
          sent = true;
        },
      ),
      throwsStateError,
    );
    expect(sent, isFalse);
    expect(row, {'xfDownloading': true});
  });
  test('receipt write failure persists an obligation, restored once', () async {
    var row = <String, Object?>{'xfDownloading': true};
    var durable = <String, Object?>{};
    var calls = 0;
    Future<void> run() => commitVerifiedXftp(
      row,
      persist: () async {
        durable = Map.of(row);
      },
      enqueue: () async {
        expect(durable['xfSaved'], true);
        expect(durable['xfReceiptPending'], true);
        if (++calls == 1) throw StateError('queue');
      },
    );
    await expectLater(run(), throwsStateError);
    row = Map.of(durable);
    await run();
    expect(durable, {'xfSaved': true});
    await run();
    expect(calls, 2);
  });
  test('cleanup failure leaves replayable marker', () async {
    final row = <String, Object?>{};
    var writes = 0;
    await expectLater(
      commitVerifiedXftp(
        row,
        persist: () async {
          if (++writes == 2) throw StateError('disk');
        },
        enqueue: () async {},
      ),
      throwsStateError,
    );
    expect(row, {'xfSaved': true, 'xfReceiptPending': true});
  });
}
