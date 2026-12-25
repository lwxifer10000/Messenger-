import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/restore_session.dart';

void main() {
  for (final persistent in [true, false]) {
    test(
      'close failure discards staging before retry, persistent=$persistent',
      () async {
        final log = <String>[];
        Future<void> step(String action) async {
          log.add(action);
          if (action == 'close' && (persistent || log.length == 1)) {
            throw StateError('close');
          }
        }

        final attempt = restoreSession(
          close: () => step('close'),
          activate: () => step('activate'),
          openCandidate: () => step('open'),
          reopenPrevious: () => step('reopen'),
          accept: () => step('accept'),
          rollback: () => step('rollback'),
        );
        if (persistent) {
          await expectLater(attempt, throwsStateError);
        } else {
          expect(await attempt, false);
        }
        expect(log, ['close', 'rollback', 'close', if (!persistent) 'reopen']);
      },
    );
  }
  for (final failure in [
    'none',
    'activate',
    'open',
    'accept',
    'rollback',
    'reopen',
  ]) {
    test('encrypted restore transition with failure at $failure', () async {
      final log = <String>[];
      Future<void> step(String name) async {
        log.add(name);
        if (failure == name ||
            (name == 'open' && {'rollback', 'reopen'}.contains(failure))) {
          throw StateError(name);
        }
      }

      final result = restoreSession(
        close: () => step('close'),
        activate: () => step('activate'),
        openCandidate: () => step('open'),
        accept: () => step('accept'),
        rollback: () => step('rollback'),
        reopenPrevious: () => step('reopen'),
      );
      if (failure == 'rollback' || failure == 'reopen') {
        await expectLater(result, throwsStateError);
      } else {
        expect(await result, failure == 'none');
      }
      expect(log, [
        'close',
        'activate',
        if (failure != 'activate') 'open',
        if (failure == 'none' || failure == 'accept') 'accept',
        if (failure != 'none') ...[
          if (failure != 'activate') 'close',
          'rollback',
          if (failure != 'rollback') 'reopen',
        ],
      ]);
    });
  }
}
