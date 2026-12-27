// Explicit loopback integration. Only notification faults are injected into
// the receiver's native SimpleX client. The Messenger mesh and store use the
// in-memory pair fixture. See signal_delivery_test.dart for JVM libsignal.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../../test/support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;

import '../../test/core_msgs_test.dart' show nodes, waitFor;
import '../../test/simplex_test.dart' show LocalEngine, pair;

class _MissedEvents extends LocalEngine {
  _MissedEvents(super.native, super.smp);

  @override
  Stream<void>? get activity => null;

  bool suppress = false;
  bool fail = false;
  int dropped = 0;
  int errors = 0;

  @override
  Future<bool> changed() async {
    final changed = await super.changed();
    if (fail) {
      errors++;
      throw const FormatException('injected drain error');
    }
    if (!suppress) return changed;
    if (changed) dropped++;
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('private SMP catches up without receiver wakeups', () async {
    nodes.clear();
    final env = Platform.environment;
    final address = File(env['TEST_SMP_FILE']!).readAsStringSync().trim();
    if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(address)) {
      fail('Private loopback only');
    }
    final dir = await Directory.systemTemp.createTemp('inbox-check');
    addTearDown(() => dir.delete(recursive: true));
    Future<NativeSimplex> open(String name) => NativeSimplex.open(
      '${dir.path}/$name',
      hex(random(32)),
      library: env['TEST_SIMPLEX_LIB']!,
    );
    final receiver = _MissedEvents(await open('b'), address);
    final (a, b) = await pair(LocalEngine(await open('a'), address), receiver);
    for (final (u, peer) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      u.core.timing['smpReceiptCheck'] = 60000;
      u.core.timing['smpReview'] = 60000;
    }
    await waitFor(() => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty);
    receiver.suppress = true;
    for (final background in [false, true]) {
      receiver.fail = background;
      b.mesh.emit('relayVisibility', {'background': background});
      final batch = [
        for (var i = 0; i < 10; i++)
          await a.core.sendText(b.id, 'batch $background message $i'),
      ];
      await waitFor(() => batch.every((m) => m.status == 'delivered'), 18000);
      for (final m in batch) {
        expect(m['deliveryRoute'], 'smp');
        expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
        expect(
          b.state.msgs(a.id)!.where((row) => row.text == m.text),
          hasLength(1),
        );
      }
      expect(a.state.outbox, isEmpty);
      if (!background) expect(receiver.dropped, greaterThan(0));
    }
    expect(receiver.errors, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
