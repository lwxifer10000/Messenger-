import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show RoutedMesh;
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;

class StableMesh extends FakeMesh implements RoutedMesh {
  final vias = <String>[];
  @override
  Future<int> sendVia(Uint8List packet, String via) {
    vias.add(via);
    return send(packet);
  }

  final Uint8List key = random(32);
  @override
  Future<({Uint8List key, bool insecure})> getDbKey() async =>
      (key: key, insecure: false);
}

void main() {
  late User a, b;
  final cores = <Core>[];
  Future<User> make(String name) async {
    final mesh = StableMesh();
    final core = Core(
      mesh: mesh,
      raw: MemoryRawStore(),
      notifier: (_) {},
      timing: {...timing, 'resendGap': 10, 'radioGrace': 100, 'tries': 1},
    );
    cores.add(core);
    await core.init();
    await core.createProfile(name);
    return User(mesh, core, core.state.profile!.ripploId, core.myInviteLink());
  }

  Future<void> prepare() async {
    a = await make('Mara');
    b = await make('Andrei');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    a.mesh.offline = b.mesh.offline = true;
  }

  setUp(() {
    nodes.clear();
    cores.clear();
  });
  tearDown(() async {
    for (final core in cores) {
      await core.close();
    }
  });

  void route(String kind, int generation) =>
      a.core.internet.networkChanged({'kind': kind, 'generation': generation});
  void link(String node, String medium, {bool up = true}) => a.core.onNeighbor({
    'node': node,
    'up': up,
    'medium': medium,
    'kbps': 100,
  });
  List<String> vias() => (a.mesh as StableMesh).vias;

  test('unknown route respects negative validation', () {
    final routes = InternetRoutes(changed: () {});
    routes.networkChanged({
      'generation': 1,
      'kind': 'unknown',
      'validated': false,
    });
    expect(routes.validated, isFalse);
  });
  test('stale network events cannot reactivate a route', () {
    var changes = 0;
    final routes = InternetRoutes(changed: () => changes++);
    routes.networkChanged({
      'generation': 3,
      'kind': 'mobile',
      'validated': false,
    });
    routes.networkChanged({'generation': 2, 'kind': 'wifi'});
    expect(routes.validated, isFalse);
    expect(routes.path, InternetPath.mobile);
    routes.restrictToRadio(true);
    routes.networkChanged({'generation': 4, 'kind': 'wifi'});
    expect(routes.radioOnly, isTrue);
    routes.close();
    routes.networkChanged({'generation': 5, 'kind': 'mobile'});
    expect(routes.path, InternetPath.wifi);
    expect(changes, 3);
  });
  test(
    'upgrading removes saved broker endpoints and keeps the local profile',
    () async {
      final raw = MemoryRawStore();
      final mesh = StableMesh();
      Core makeCore() => Core(mesh: mesh, raw: raw, notifier: (_) {});
      final old = makeCore();
      await old.init();
      await old.createProfile('Ana');
      final profileId = old.state.profile!.ripploId;
      await old.db.put('relays', 'contact', {
        'addresses': ['test.mosquitto.org:8883'],
      });
      await old.close();
      final current = makeCore();
      cores.add(current);
      await current.init();
      expect(current.state.profile!.ripploId, profileId);
      expect(await current.db.keysByPrefix('relays', ''), isEmpty);
    },
  );

  test(
    'LAN loss in flight retries the encrypted packet via Bluetooth with fresh id',
    () async {
      await prepare();
      final node = a.core.nodeOf(b.id)!;
      a.mesh.offline = b.mesh.offline = false;
      link(node, 'lan');
      final packets = <Uint8List>[];
      vias().clear();
      a.mesh.sendHook = (p) async {
        if (decodePacket(p).type != PacketType.data) return null;
        packets.add(p);
        if (packets.length == 1) return 1;
        return null;
      };
      final m = await a.core.sendText(b.id, 'salut');
      await waitFor(() => packets.isNotEmpty);
      link(node, 'ble');
      await waitFor(() => m.status == 'delivered', 1200);
      expect(m['deliveryRoute'], 'bluetooth');
      expect(vias(), [node, node]);
      expect(
        decodePacket(packets.first).payload,
        decodePacket(packets.last).payload,
      );
      expect(pktId(packets.first), isNot(pktId(packets.last)));
      expect(b.state.msgs(a.id)!.where((x) => x.text == m.text), hasLength(1));
    },
  );

  test(
    'a station alone never drains the queue, recent reach allows one unpaused text',
    () async {
      await prepare();
      final held = await a.core.sendText(b.id, 'pauză');
      await waitFor(() => held.waiting);
      await a.core.setRetryPaused(held.id, true);
      final m = await a.core.sendText(b.id, 'primul');
      await waitFor(() => m.waiting);
      await pause(10);
      final next = await a.core.sendText(b.id, 'următorul');
      await waitFor(() => next.waiting);
      vias().clear();
      a.mesh.offline = b.mesh.offline = false;
      final peer = a.state.contact(b.id)!;
      peer['loraAt'] = DateTime.now().millisecondsSinceEpoch - 31 * 60000;
      link('station', 'lora');
      await pause(200);
      expect(vias(), isEmpty);
      link('station', 'lora', up: false);
      peer['loraAt'] = DateTime.now().millisecondsSinceEpoch;
      link('station', 'lora');
      await waitFor(() => m.status == 'delivered', 2000);
      await pause(150);
      expect(m['deliveryRoute'], 'radio');
      expect(next.waiting && held.waiting, true);
      expect(vias(), ['radio']);
    },
  );

  for (final medium in ['ble', 'wifi-direct']) {
    test(
      'a direct $medium path replaces only the matching radio attempt',
      () async {
        await prepare();
        a.mesh.offline = b.mesh.offline = false;
        final node = a.core.nodeOf(b.id)!;
        link('station', 'lora');
        vias().clear();
        final packets = <Uint8List>[];
        a.mesh.sendHook = (p) async {
          if (decodePacket(p).type != PacketType.data) return null;
          packets.add(p);
          return 1;
        };
        final m = await a.core.sendText(b.id, 'mesaj în tranzit');
        await waitFor(() => packets.isNotEmpty);
        expect(vias(), ['radio']);
        link('other', medium);
        await pause(40);
        expect(vias(), ['radio']);
        link(node, medium);
        await waitFor(() => packets.length == 2, 1000);
        expect(vias(), ['radio', node]);
        expect(pktId(packets.first), isNot(pktId(packets.last)));
        expect(
          decodePacket(packets.first).payload,
          decodePacket(packets.last).payload,
        );
        // A late radio ACK belongs to the superseded outer packet.
        a.mesh.emit('packet', {
          'packet': encodePacket(
            type: PacketType.ack,
            dest: decodePacket(packets.first).id,
          ),
          'from': 'self',
        });
        await pause(30);
        expect(m.status, 'sending');
        await a.mesh.rawSend(packets.last);
        await waitFor(() => m.status == 'delivered');
        expect(m['deliveryRoute'], medium == 'ble' ? 'bluetooth' : 'localWifi');
        expect(
          b.state.msgs(a.id)!.where((x) => x.text == m.text),
          hasLength(1),
        );
        expect(await a.core.db.isQueued(m.id), false);
      },
    );
  }

  test('radio only keeps an in-flight packet on the station', () async {
    await prepare();
    a.mesh.offline = b.mesh.offline = false;
    link('station', 'lora');
    a.core.internet.restrictToRadio(true);
    vias().clear();
    Uint8List? held;
    a.mesh.sendHook = (p) async {
      held = p;
      return 1;
    };
    final m = await a.core.sendText(b.id, 'doar radio');
    await waitFor(() => held != null);
    link(a.core.nodeOf(b.id)!, 'lan');
    await pause(50);
    expect(vias(), ['radio']);
    await a.mesh.rawSend(held!);
    await waitFor(() => m.status == 'delivered');
    expect(m['deliveryRoute'], 'radio');
  });

  test(
    'a link lost on automatic retry allows one recent radio fallback',
    () async {
      await prepare();
      final pending = await a.core.sendText(b.id, 'de reluat');
      await waitFor(() => pending.waiting);
      final node = a.core.nodeOf(b.id)!;
      a.state.contact(b.id)!['loraAt'] = DateTime.now().millisecondsSinceEpoch;
      a.mesh.offline = b.mesh.offline = false;
      link('station', 'lora');
      link(node, 'lan');
      vias().clear();
      a.mesh.sendHook = (_) async => vias().last == node ? 1 : null;
      a.core.resendFor(b.id);
      await waitFor(() => vias().contains(node));
      link(node, 'lan', up: false);
      await waitFor(() => pending.status == 'delivered', 1200);
      expect(vias(), [node, 'radio']);
      expect(pending['deliveryRoute'], 'radio');
    },
  );

  test(
    'native refusal with zero branches releases the waiter immediately',
    () async {
      await prepare();
      link(a.core.nodeOf(b.id)!, 'lan');
      a.mesh.sendHook = (_) async => 0;
      final m = await a.core.sendText(b.id, 'conexiune pierdută');
      await waitFor(() => m.waiting, 800);
      expect(await a.core.db.isQueued(m.id), true);
    },
  );

  test(
    'a network transition cannot preempt an in-flight mesh thumbnail',
    () async {
      await prepare();
      a.mesh.offline = b.mesh.offline = false;
      link('station', 'lora');
      vias().clear();
      Uint8List? held;
      a.mesh.sendHook = (p) async {
        held ??= p;
        return 1;
      };
      final thumbnail = "m32:${'A' * 747}=";
      final m = await a.core.sendText(b.id, thumbnail);
      await waitFor(() => held != null);
      route('mobile', 1);
      await pause(40);
      expect(m.status, 'sending');
      expect(vias(), ['radio']);
      await a.mesh.rawSend(held!);
      await waitFor(() => m.status == 'delivered');
      expect(m['deliveryRoute'], 'radio');
      expect(m['viaInternet'], isNull);
    },
  );

  test('oversized encrypted radio packet stays queued', () async {
    await prepare();
    link('station', 'lora');
    vias().clear();
    a.mesh.sealHook = (_, _) async => Uint8List(3600);
    final m = await a.core.sendText(b.id, 'text');
    await waitFor(() => m.waiting);
    expect(vias(), isEmpty);
    expect(await a.core.db.isQueued(m.id), true);
  });
}
