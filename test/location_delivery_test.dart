import 'package:flutter_test/flutter_test.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  test(
    'GPS and manual pins keep the legacy text and carry separate metadata',
    () async {
      final a = await user('Alice'), b = await user('Bob');
      addTearDown(a.core.close);
      addTearDown(b.core.close);
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      const geo = 'geo:44.42680,26.10250';
      for (final accuracy in <int?>[12, null]) {
        final m = await a.core.sendLocation(b.id, geo, accuracy, null);
        await waitFor(() => m.status == 'delivered');
        expect(m['pointFix'], accuracy ?? 0);
        expect(a.core.textBody(m, 'group')['pointFix'], accuracy ?? 0);
        final received = b.state.msgs(a.id)!.last;
        expect(received.text, geo);
        expect(received['pointFix'], accuracy ?? 0);
      }
      final plain = await a.core.sendText(b.id, geo);
      await waitFor(() => plain.status == 'delivered');
      expect(b.state.msgs(a.id)!.last['pointFix'], isNull);
    },
  );
}
