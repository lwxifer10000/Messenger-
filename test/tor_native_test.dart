import 'dart:async' show StreamIterator;
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/simplex/tor.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;

import 'core_msgs_test.dart' show waitFor, pause, nodes;
import 'simplex_test.dart' show LocalEngine, pair, path;

// A rejecting SOCKS endpoint, never a public relay. Any direct connection
// to the working lab SMP server would violate the selected policy.
class _Gate implements TorGateway {
  int? port;
  int stops = 0;
  @override
  Future<int?> poll() async => port;
  @override
  Future<void> stop() async {
    stops++;
  }
}

// Test transport only. Regardless of the requested destination, this fixture
// has exactly one permitted upstream, the local test server.
Future<void> _forward(
  Socket client,
  int labPort,
  void Function() connected,
) async {
  // SimpleX tears down TCP immediately when we switch profiles.
  void checkClose(Object error) {
    expect(error, isA<SocketException>());
    expect((error as SocketException).osError?.errorCode, anyOf(104, 32));
  }

  client.done.then<void>((_) {}, onError: checkClose);
  final chunks = StreamIterator(client);
  final input = <int>[];
  Future<List<int>> read(int n) async {
    while (input.length < n) {
      if (!await chunks.moveNext()) throw const SocketException('end');
      input.addAll(chunks.current);
    }
    final result = input.sublist(0, n);
    input.removeRange(0, n);
    return result;
  }

  Future<int> byte() async => (await read(1)).single;
  Socket? upstream;
  try {
    expect(await byte(), 5);
    final methods = await read(await byte());
    final method = methods.contains(2) ? 2 : 0;
    client.add([5, method]);
    if (method == 2) {
      expect(await byte(), 1);
      await read(await byte());
      await read(await byte());
      client.add([1, 0]);
    }
    expect(await read(3), [5, 1, 0]);
    final type = await byte();
    if (type == 3) {
      expect(String.fromCharCodes(await read(await byte())), '127.0.0.1');
    } else {
      expect(type, 1);
      expect(await read(4), [127, 0, 0, 1]);
    }
    expect((await byte()) * 256 + await byte(), labPort);
    final server = upstream = await Socket.connect(
      InternetAddress.loopbackIPv4,
      labPort,
    );
    server.done.then<void>((_) {}, onError: checkClose);
    connected();
    client.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]);
    server.listen(
      client.add,
      onDone: client.destroy,
      onError: (Object e) {
        checkClose(e);
        client.destroy();
      },
    );
    if (input.isNotEmpty) server.add(input);
    while (await chunks.moveNext()) {
      server.add(chunks.current);
    }
  } on SocketException catch (e) {
    checkClose(e);
  } finally {
    upstream?.destroy();
    client.destroy();
    await chunks.cancel();
  }
}

void main() {
  final library = Platform.environment['TEST_SIMPLEX_LIB'];
  if (library == null) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native SimpleX cannot bypass SOCKS when the relay is reachable',
    () async {
      nodes.clear();
      final smp = File(
        Platform.environment['TEST_SMP_FILE']!,
      ).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
        throw StateError('Loopback only');
      }
      final dir = await Directory.systemTemp.createTemp('tor-smp-');
      addTearDown(() => dir.delete(recursive: true));
      Future<LocalEngine> make(String name) async => LocalEngine(
        await NativeSimplex.open(
          '${dir.path}/$name',
          hex(random(32)),
          library: library,
        ),
        smp,
      );
      final gate = _Gate();
      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxy.close);
      var attempts = 0;
      proxy.listen((s) async {
        final greeting = await s.first;
        expect(greeting.first, 5);
        attempts++;
        s.add([5, 255]);
        await s.close();
      });
      final x = await make('one'), y = await make('two');
      final (a, b) = await pair(x, y, gateway: gate);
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
      await a.core.changeSecurityProfile(SecurityProfile.maximum, useTor: true);
      await pause(500);
      expect(x.running, false);
      gate.port = proxy.port;
      path(a, 'mobile', 2);
      await waitFor(() => attempts > 0, 14000);
      final queued = await a.core.sendText(b.id, 'over socks');
      await pause(2200);
      int received() =>
          b.state.msgs(a.id)?.where((m) => m.text == 'over socks').length ?? 0;
      expect(received(), 0);
      expect(queued.status, isNot('delivered'));
      gate.port = null;
      path(a, 'wifi', 3);
      await waitFor(() => !x.running && !a.core.profileBusy, 12000);
      expect(a.core.mobile.torReady, false);
      final bridge = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(bridge.close);
      var forwarded = 0;
      bridge.listen(
        (client) =>
            _forward(client, int.parse(smp.split(':').last), () => forwarded++),
      );
      gate.port = bridge.port;
      path(a, 'mobile', 4);
      await waitFor(() => forwarded > 0, 15000);
      await waitFor(() => queued.status == 'delivered', 22000);
      expect(received(), 1);
      expect(a.core.mobile.torReady, true);
      expect(a.core.rtc.available(b.id), false);
      expect(a.core.xftp.available(b.id), false);
      final reply = await b.core.sendText(a.id, 'reply through proxy');
      await waitFor(
        () => reply.status == 'delivered' && !a.core.profileBusy,
        18000,
      );
      expect(
        a.state.msgs(b.id)!.where((m) => m.text == 'reply through proxy'),
        hasLength(1),
      );
      await a.core.changeSecurityProfile(SecurityProfile.balanced);
      expect(gate.stops, greaterThan(0));
      final after = await a.core.sendText(b.id, 'after opt-out');
      await waitFor(() => after.status == 'delivered', 22000);
      expect(received(), 1);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
