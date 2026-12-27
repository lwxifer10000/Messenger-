// Two in-memory peers with real Kotlin SignalCore and a private native SMP.
// Run explicitly with the environment documented in MESSAGE_DELIVERY_AUDIT.md.
import 'dart:async';
import 'dart:convert'
    show ascii, base64Decode, base64Encode, LineSplitter, jsonDecode, utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/mesh_packet.dart';
import '../../test/support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, unhex, random;

import '../../test/core_msgs_test.dart' hide main;
import '../../test/internet_routes_test.dart' show StableMesh;
import '../../test/simplex_test.dart' show LocalEngine, phone, path;

// Fail the first journal write on each receiver after local-to-SMP handover.
// No replay of the consumed packet should be necessary to finish delivery.
class _JournalFault extends MemoryRawStore {
  int failures = 0;

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (failures == 0 && store == 'kv' && key.contains('/inbox/')) {
      failures++;
      throw StateError('transient journal failure');
    }
    await super.put(store, key, value, idx: idx);
  }
}

class _Peer extends StableMesh {
  _Peer(this.child);
  final Process child;
  late final lines = StreamIterator(
    child.stdout.transform(ascii.decoder).transform(const LineSplitter()),
  );
  Future<void> queue = Future.value();
  int opens = 0, originals = 0, probes = 0;
  bool dropReceipt = false;
  bool suppressAck = false;
  final drop = <String>{};

  Future<List<Uint8List>> rpc(String op, [List<Uint8List> args = const []]) {
    final result = queue.then((_) async {
      child.stdin.writeln([op, ...args.map(base64Encode)].join(' '));
      if (!await lines.moveNext().timeout(const Duration(seconds: 10))) {
        throw StateError('Signal JVM stopped');
      }
      final line = lines.current;
      if (line.startsWith('!')) {
        throw StateError('Signal operation $op rejected');
      }
      return line.split(' ').map(base64Decode).toList();
    });
    queue = result.then<void>(
      (_) {},
      onError: (Object error) {
        fail('Signal RPC $op failed');
      },
    );
    return result;
  }

  @override
  bool get devCrypto => false;
  @override
  Future<({Uint8List bundle, Uint8List ik})> signalInit() async {
    final p = await rpc('init');
    return (bundle: p.first, ik: p.last);
  }

  @override
  Future<String> signalAddContact(Uint8List bundle) async =>
      hex((await rpc('contact', [bundle])).single);
  @override
  Future<Uint8List> signalProof(
    Uint8List ik,
    Uint8List n,
    Uint8List challengerTag,
    Uint8List proverTag,
  ) async => (await rpc('proof', [ik, n, challengerTag, proverTag])).single;
  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async {
    final type = jsonDecode(utf8.decode(plaintext))['t'];
    final packet = (await rpc('seal', [unhex(tag), plaintext])).single;
    if (type == 'msg') {
      originals++;
      if (suppressAck) drop.add(base64Encode(packet));
    }
    if (type == 'savedCheckV1') probes++;
    if (type == 'savedV1' && dropReceipt) {
      dropReceipt = false;
      drop.add(base64Encode(packet));
    }
    return packet;
  }

  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) async {
    final p = await rpc('open', [payload]);
    opens++;
    return (tag: hex(p.first), ik: p[1], plaintext: p.last);
  }

  Future<void> stop() async {
    await child.stdin.close();
    try {
      expect(await child.exitCode.timeout(const Duration(seconds: 5)), 0);
    } finally {
      child.kill();
      await lines.cancel();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('saved receipt and handover use the same libsignal peers', () async {
    nodes.clear();
    final env = Platform.environment;
    final address = File(env['TEST_SMP_FILE']!).readAsStringSync().trim();
    if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(address)) {
      fail('Private loopback only');
    }
    final dir = await Directory.systemTemp.createTemp('signal-delivery');
    addTearDown(() => dir.delete(recursive: true));
    final stores = <_JournalFault>[];
    Future<User> make(String name) async {
      final mesh = _Peer(
        await Process.start('java', [
          '-Djava.io.tmpdir=${dir.path}',
          '-cp',
          env['TEST_SIGNAL_CP']!,
          'SignalLoopback',
        ]),
      );
      unawaited(mesh.child.stderr.drain<void>());
      addTearDown(mesh.stop);
      final engine = LocalEngine(
        await NativeSimplex.open(
          '${dir.path}/$name',
          hex(random(32)),
          library: env['TEST_SIMPLEX_LIB']!,
        ),
        address,
      );
      final storage = _JournalFault();
      stores.add(storage);
      return phone(name, engine, device: mesh, storage: storage);
    }

    final a = await make('one'), b = await make('two');
    final x = a.mesh as _Peer, y = b.mesh as _Peer;
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    connect(x, y);
    await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
    for (final (u, other) in [(a, b), (b, a)]) {
      u.mesh.emit('neighbor', {
        'node': other.mesh.node,
        'up': true,
        'medium': 'ble',
        'kbps': 95,
      });
    }
    await waitFor(
      () =>
          a.state.neighbors.first.medium == 'ble' &&
          b.state.neighbors.first.medium == 'ble',
    );
    final start = x.originals;
    var dropped = 0;
    y.sendHook = (raw) async {
      final p = decodePacket(raw);
      if (p.type == PacketType.data && y.drop.remove(base64Encode(p.payload))) {
        dropped++;
        y.emit('packet', {
          'packet': encodePacket(type: PacketType.ack, dest: p.id),
          'from': 'self',
        });
        return 1;
      }
      return null;
    };
    var suppressed = 0;
    x.sendHook = (raw) async {
      final p = decodePacket(raw);
      if (p.type != PacketType.data ||
          !x.drop.remove(base64Encode(p.payload))) {
        return null;
      }
      suppressed++;
      y.emit('packet', {'packet': raw, 'from': x.node});
      return 1;
    };
    for (var i = 1; i <= 40; i++) {
      x.suppressAck = i > 20;
      y.dropReceipt = true;
      final m = await a.core.sendText(b.id, 'local $i');
      await waitFor(() => m.status == 'delivered');
      expect(m['readByPeer'], isNot(true));
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
      expect(dropped, i);
      expect(x.originals, start + i);
      expect(x.probes, i);
    }
    expect(suppressed, 20);
    x.suppressAck = false;
    x.sendHook = null;
    final both = [a, b]..sort((u, v) => u.id.compareTo(v.id));
    for (final u in both) {
      await u.core.saveSettings({'readReceipts': true});
      await u.core.mobile.enable(await u.core.mobile.policy());
    }
    await waitFor(
      () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
      20000,
    );
    for (final (u, peer) in [(a, b), (b, a)]) {
      u.mesh.offline = true;
      u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
      path(u, 'mobile', 2);
    }
    await waitFor(() => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty);
    for (var i = 0; i < 20; i++) {
      final (u, v) = i.isEven ? (a, b) : (b, a);
      final msg = await u.core.sendText(v.id, 'internet $i');
      await waitFor(() => msg.status == 'delivered');
      expect(msg['deliveryRoute'], 'smp');
      expect(await v.core.db.hasMsg('${u.id}.${msg.id}'), true);
      expect(
        v.state.msgs(u.id)!.where((row) => row.text == msg.text),
        hasLength(1),
      );
      v.core.markRead(u.id);
      await waitFor(() => msg['readByPeer'] == true);
    }
    expect(stores.map((s) => s.failures), [1, 1]);
    for (final u in both) {
      expect(u.state.outbox, isEmpty);
      expect((u.mesh as _Peer).opens, greaterThanOrEqualTo(20));
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
