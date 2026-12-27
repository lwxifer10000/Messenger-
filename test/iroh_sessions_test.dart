import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart' show MobileFallback;

import 'core_msgs_test.dart' show waitFor;
import 'simplex_test.dart' show Mailbox, pair, path;

void main() {
  test('only quiet event-driven background sessions extend their sweep', () {
    expect(MobileFallback.idleSweep(2000, 7, busy: false), 8000);
    expect(MobileFallback.idleSweep(2000, 8, busy: false), 16000);
    expect(MobileFallback.idleSweep(2000, 8, busy: true), 8000);
    expect(MobileFallback.idleSweep(3000, 8, busy: false), 16000);
  });
  test('Iroh needs both verified peers and closes on handover', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y, legacy: false);
    await a.core.markVerified(b.id);
    await b.core.markVerified(a.id);
    // FakeMesh uses a test envelope. This exercises the production route
    // guards and wire callbacks, not the native Signal implementation.
    a.state.devCrypto = true;
    expect(a.core.canQuic(b.id), isFalse);
    a.state.devCrypto = b.state.devCrypto = false;
    expect(a.core.canQuic(b.id), isTrue);
    expect(b.core.canQuic(a.id), isTrue);
    a.core.startQuic(b.id);
    await waitFor(() => y.frames.isNotEmpty, 8000);
    expect(b.core.quicOpen(a.id), isFalse);
    b.core.startQuic(a.id);
    await waitFor(() => a.core.quicReady(b.id) && b.core.quicReady(a.id), 12000);
    final text = await a.core.sendText(b.id, 'local QUIC');
    await waitFor(() => text.status == 'delivered', 10000);
    expect(text['deliveryRoute'], 'iroh');
    expect(b.state.msgs(a.id)!.where((m) => m.text == 'local QUIC'), hasLength(1));
    path(a, 'mobile', 2);
    await waitFor(() => !a.core.quicOpen(b.id));
    await waitFor(() => a.core.mobile.available(b.id));
    final next = await a.core.sendText(b.id, 'after handover');
    await waitFor(() => next.status == 'delivered', 10000);
    expect(next['deliveryRoute'], 'smp');
  }, skip: !const bool.fromEnvironment('IROH_LAB'),
      timeout: const Timeout(Duration(seconds: 70)));
}
