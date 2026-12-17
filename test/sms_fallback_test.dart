import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/native_sms.dart';
import 'core_msgs_test.dart' hide main;

class _Sms extends NativeSms {
  int attempts = 0, sim = 7;
  bool fail = false, ready = true;
  @override
  Future<SmsAccess> status() async => SmsAccess({
    'available': true,
    'role': ready,
    'ready': ready,
    'sims': [
      {'id': sim, 'slot': 1},
    ],
    'defaultId': sim,
  });
  @override
  Future<int> segments(int sim, String body) async => 1;
  @override
  Future<int> send(
    int sim,
    String address,
    String body,
    int parts, {
    bool report = false,
  }) async {
    attempts++;
    expect(address, '+40712345678');
    expect(body, 'salut');
    if (fail) throw Exception('callback lost');
    return 17;
  }
}

void main() {
  late User a, b;
  late _Sms sms;
  setUp(() async {
    nodes.clear();
    sms = _Sms();
    a = await user('Ana', {...timing, 'tries': 1});
    b = await user('Dan');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    b.mesh.offline = true;
    a.core.internet.networkChanged({'kind': 'none', 'generation': 1});
    final peer = a.core.contactOf(b.id)!;
    peer['simNumber'] = '+40712345678';
    peer['smsFallback'] = 7;
  });
  for (final ambiguous in [false, true]) {
    test(
      'carrier dispatch once even with missing callback $ambiguous',
      () async {
        sms.fail = ambiguous;
        final m = await a.core.sendTypedText(b.id, 'salut', null, sms);
        expect(m.status, ambiguous ? 'smsUnknown' : 'smsSubmitted');
        expect(await a.core.db.isQueued(m.id), isFalse);
        await a.core.retry(m.id);
        expect(sms.attempts, 1);
      },
    );
  }
  for (final reason in ['consent', 'sim', 'role', 'network', 'location']) {
    test('no automatic SMS for $reason', () async {
      if (reason == 'consent') a.core.contactOf(b.id)!.remove('smsFallback');
      if (reason == 'sim') sms.sim = 8;
      if (reason == 'role') sms.ready = false;
      if (reason == 'network') {
        a.core.internet.networkChanged({'kind': 'mobile', 'generation': 2});
      }
      final m = await a.core.sendTypedText(
        b.id,
        reason == 'location' ? 'geo:44,26' : 'salut',
        null,
        sms,
      );
      expect(sms.attempts, 0);
      expect(m.retryPaused, isFalse);
      expect(await a.core.db.isQueued(m.id), isTrue);
    });
  }
}
