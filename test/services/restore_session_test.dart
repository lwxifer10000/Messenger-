import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/restore_session.dart';

void main() {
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
