import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;

import 'core_msgs_test.dart' show waitFor, pause, nodes;
import 'simplex_test.dart' show LocalEngine, pair, path;

void main() {
  final library = Platform.environment['TEST_SIMPLEX_LIB'];
  if (library == null) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native SMP resumes for new messages while Maximum messages stay pinned',
    () async {
      nodes.clear();
      final smp = File(
        Platform.environment['TEST_SMP_FILE']!,
      ).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
        throw StateError('Local SMP only');
      }
      final dir = await Directory.systemTemp.createTemp('profile-local-');
      addTearDown(() => dir.delete(recursive: true));
      Future<LocalEngine> make(String name) async => LocalEngine(
        await NativeSimplex.open(
          '${dir.path}/$name',
          hex(random(32)),
          library: library,
        ),
        smp,
      );
      final x = await make('a'), y = await make('b');
      final (a, b) = await pair(x, y);
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      }
      await waitFor(
        () =>
            a.state.neighbors.isEmpty &&
            b.state.neighbors.isEmpty &&
            !a.core.profileBusy,
      );
      await a.core.changeSecurityProfile(SecurityProfile.maximum);
      expect(x.running, false);
      final queued = await a.core.sendText(b.id, 'profile queue');
      path(a, 'mobile', 2);
      await pause(1500);
      expect(x.running, false);
      expect(queued.status, isNot('delivered'));
      int received() =>
          b.state.msgs(a.id)?.where((m) => m.text == 'profile queue').length ??
          0;
      expect(received(), 0);
      await waitFor(() => !a.core.profileBusy);
      await a.core.changeSecurityProfile(SecurityProfile.balanced);
      await waitFor(() => a.core.mobile.available(b.id), 20000);
      expect(x.running, true);
      await a.core.retry(queued.id);
      final fresh = await a.core.sendText(b.id, 'ordinary after resume');
      await waitFor(() => fresh.status == 'delivered', 20000);
      expect(fresh['torRequired'], isNull);
      expect(queued['torRequired'], true);
      expect(queued.waiting, true);
      expect(received(), 0);
      final reply = await b.core.sendText(a.id, 'reply after resume');
      await waitFor(() => reply.status == 'delivered', 15000);
      expect(
        a.state.msgs(b.id)!.where((m) => m.text == 'reply after resume'),
        hasLength(1),
      );
      expect(received(), 0);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
