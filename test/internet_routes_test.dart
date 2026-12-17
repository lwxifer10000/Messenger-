import 'dart:async';
import 'dart:convert' show latin1;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' show RoutedMesh;
import 'package:ripplo/mesh/mqtt_relay.dart';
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

class Bus {
  final clients = <Wire>[];
  final packets = <({String address, String topic, Uint8List body})>[];
  final drop = <String>{};
  int dials = 0;
  final delay = <String, int>{};
  bool tamper = false;
  bool loseReceipt = false;
  bool duplicate = false;
  Future<RelayWire> dial(
    RelayAddress endpoint,
    List<String> topics,
    RelayInput input,
    void Function() disconnected,
  ) async {
    dials++;
    final w = Wire(this, endpoint.toString(), topics, input, disconnected);
    clients.add(w);
    return w;
  }
}

class Wire implements MonitoredRelay {
  int checks = 0;
  @override
  void check({required bool publishing, bool urgent = false}) {
    if (urgent) checks++;
  }

  Wire(this.bus, this.address, this.topics, this.input, this.disconnected);
  final Bus bus;
  final String address;
  final List<String> topics;
  final RelayInput input;
  final void Function() disconnected;
  @override
  void close() {
    if (bus.clients.remove(this)) disconnected();
  }

  @override
  void publish(String topic, Uint8List payload) {
    bus.packets.add((address: address, topic: topic, body: payload));
    if (bus.drop.contains(address)) return;
    if (bus.loseReceipt && payload.length == 45) return;
    if (bus.tamper) payload.last ^= 1;
    for (final w in bus.clients.toList()) {
      if (w.address == address && w.topics.contains(topic)) {
        final ms = bus.delay[address] ?? 0;
        if (ms == 0) {
          scheduleMicrotask(() => w.input(topic, payload));
        } else {
          Timer(Duration(milliseconds: ms), () => w.input(topic, payload));
        }
        if (bus.duplicate) scheduleMicrotask(() => w.input(topic, payload));
      }
    }
  }
}

void main() {
  test(
    'TLS endpoints are canonical and reject schemes, credentials and wildcard topics',
    () {
      expect(
        RelayAddress.parse(' Host.Example ').toString(),
        'host.example:8883',
      );
      for (final s in [
        '',
        'http://example.org',
        'mqtt://x',
        'user@host',
        '*:8883',
        'a:0',
        'a:-1',
        'a:65536',
        'a:b',
        'a:1:2',
        'foo/+/b',
        'host name',
        'a..b',
      ]) {
        expect(() => RelayAddress.parse(s), throwsFormatException);
      }
    },
  );
  test(
    'MQTT decoder handles fragmented and coalesced frames with a bounded length',
    () {
      final out = <int>[];
      final frames = MqttFrames((type, data) {
        out.add(type);
        out.add(data.length);
      });
      final all = concat([
        mqttFrame(0x20, [0, 0]),
        mqttFrame(0x30, Uint8List(65536)),
        mqttFrame(0xd0, []),
      ]);
      for (var i = 0; i < all.length; i += 7) {
        frames.add(Uint8List.sublistView(all, i, (i + 7).clamp(0, all.length)));
      }
      expect(out, [32, 2, 48, 65536, 208, 0]);
      expect(
        () => frames.add(Uint8List.fromList([0x30, 255, 255, 255, 255])),
        throwsFormatException,
      );
      expect(() => mqttFrame(0x30, Uint8List(70000)), throwsFormatException);
    },
  );

  testWidgets('MQTT shares healthy presence ticks and limits urgent pings', (
    tester,
  ) async {
    var clock = 0, pings = 0, failures = 0;
    final health = RelayHealth(() => pings++, () => failures++, () => clock);
    for (var i = 0; i < 10; ++i) {
      clock += 55000;
      health.check(publishing: true);
      health.heard();
    }
    expect(pings, 0);
    health.check(publishing: false);
    expect(pings, 1);
    health.check(publishing: false, urgent: true);
    expect(pings, 1);
    await tester.pump(const Duration(seconds: 3));
    health.heard(pong: true);
    await tester.pump(const Duration(seconds: 10));
    expect(failures, 0);
    clock += 70000;
    health.check(publishing: true);
    health.check(publishing: false, urgent: true);
    await tester.pump(const Duration(seconds: 4));
    expect(failures, 1);
    expect(pings, 2);
    health.check(publishing: false);
    expect(pings, 2);
  });

  testWidgets('an idle relay times out once and closing cancels the deadline', (
    tester,
  ) async {
    var failures = 0;
    RelayHealth make() => RelayHealth(() {}, () => failures++, () => 0);
    final alive = make();
    final closed = make();
    alive.check(publishing: false);
    closed.check(publishing: false);
    closed.close();
    await tester.pump(const Duration(seconds: 9));
    expect(failures, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(failures, 1);
    alive.close();
  });

  testWidgets(
    'offline background contact backs off and resume probes immediately',
    (tester) async {
      final bus = Bus();
      final routes = InternetRoutes(
        receive: (_, _, _) async => true,
        wake: (_) {},
        changed: () {},
        dial: bus.dial,
      );
      routes.configure(
        'peer',
        [RelayAddress.parse('one.example')],
        Uint8List(32),
        first: true,
      );
      routes.visibilityChanged({'background': true});
      await tester.pump(Duration.zero);
      expect(bus.packets, hasLength(1));
      for (int i = 0; i < 8; ++i) {
        await tester.pump(const Duration(seconds: 55));
      }
      // Initial hello, then probes at 55, 165 and 385 seconds.
      expect(bus.packets, hasLength(4));
      routes.visibilityChanged({'background': false, 'awayMs': 440000});
      await tester.pump();
      expect(bus.packets, hasLength(5));
      expect(bus.clients.single.checks, 1);
      routes.visibilityChanged({'background': false, 'awayMs': 440000});
      routes.visibilityChanged({'background': true});
      routes.visibilityChanged({'background': false, 'awayMs': 100});
      await tester.pump();
      expect(bus.clients.single.checks, 1);
      routes.close();
    },
  );

  testWidgets(
    'a returning peer gets an immediate handshake during idle backoff',
    (tester) async {
      final bus = Bus();
      InternetRoutes make() => InternetRoutes(
        receive: (_, _, _) async => true,
        wake: (_) {},
        changed: () {},
        dial: bus.dial,
      );
      final first = make(), second = make();
      final hosts = [RelayAddress.parse('one.example')];
      final key = Uint8List(32);
      first.configure('b', hosts, key, first: true, calls: true);
      first.visibilityChanged({'background': true});
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(seconds: 220));
      expect(first.callReady('b'), false);
      second.configure('a', hosts, key, first: false, calls: true);
      await tester.pump(Duration.zero);
      expect(first.callReady('b'), true);
      expect(second.callReady('a'), true);
      await tester.pump(const Duration(seconds: 110));
      expect(first.callReady('b'), true);
      expect(second.callReady('a'), true);
      first.close();
      second.close();
    },
  );

  late Bus bus;
  late User a, b;
  const server = 'one.example:8883';
  const other = 'two.example:8883';
  final cores = <Core>[];
  Future<User> make(String name, [RelayDial? dial]) async {
    final mesh = StableMesh();
    final core = Core(
      mesh: mesh,
      raw: MemoryRawStore(),
      notifier: (_) {},
      timing: {
        ...timing,
        'netAck': dial == null ? 350 : 3000,
        'resendGap': 10,
        'switchDelay': 55,
        'radioGrace': 100,
        'tries': 1,
      },
      relayDial: dial ?? bus.dial,
    );
    cores.add(core);
    await core.init();
    await core.createProfile(name);
    return User(mesh, core, core.state.profile!.ripploId, core.myInviteLink());
  }

  Future<void> prepare([RelayDial? dial]) async {
    a = await make('Mara', dial);
    b = await make('Andrei', dial);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    a.mesh.offline = b.mesh.offline = true;
  }

  Future<void> pair([List<String> endpoints = const [server]]) async {
    await a.core.setInternetRelays(b.id, endpoints);
    await b.core.setInternetRelays(a.id, endpoints);
    await waitFor(
      () =>
          a.core.internet.status(b.id) == RelayStatus.online &&
          b.core.internet.status(a.id) == RelayStatus.online,
      5000,
    );
  }

  setUp(() {
    bus = Bus();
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

  test(
    'resume interrupts backoff but never bypasses radio-only mode',
    () async {
      await prepare();
      await a.core.setInternetRelays(b.id, [server]);
      await waitFor(() => bus.clients.isNotEmpty);
      void resume() {
        a.mesh.emit('relayVisibility', {'background': true});
        a.mesh.emit('relayVisibility', {'background': false, 'awayMs': 60000});
      }

      bus.clients.single.close();
      expect(a.core.internet.status(b.id), RelayStatus.retry);
      resume();
      await waitFor(() => bus.dials == 2, 1200);
      a.core.internet.restrictToRadio(true);
      resume();
      await pause(120);
      expect(bus.dials, 2);
      expect(bus.clients, isEmpty);
    },
  );

  test(
    'Wi-Fi to cellular before receipt retries the same message only once',
    () async {
      await prepare();
      route('wifi', 1);
      await pair();
      bus.loseReceipt = true;
      final m = await a.core.sendText(b.id, 'pod');
      await waitFor(() => b.state.msgs(a.id)!.last.text == m.text);
      a.mesh.emit('networkRoute', {'kind': 'mobile', 'generation': 3});
      await waitFor(() => a.core.internet.path == InternetPath.mobile);
      route('none', 2);
      route('wifi', 3);
      bus.loseReceipt = false;
      await waitFor(() => m.status == 'delivered', 5000);
      expect(m['deliveryRoute'], 'mobile');
      expect(bus.dials, 3);
      expect(b.state.msgs(a.id)!.where((x) => x.text == m.text), hasLength(1));
      expect(await a.core.db.isQueued(m.id), false);
    },
  );

  test(
    'offline suppresses dials and quick switches coalesce even on the same transport',
    () async {
      await prepare();
      await pair();
      route('none', 1);
      expect(bus.clients, hasLength(1));
      expect(a.core.internet.status(b.id), RelayStatus.offline);
      final m = await a.core.sendText(b.id, 'în așteptare');
      await waitFor(() => m.waiting);
      await a.core.setRetryPaused(m.id, true);
      await pause(120);
      expect(bus.dials, 2);
      route('mobile', 2);
      route('wifi', 3);
      route('wifi', 4);
      expect(a.core.internet.status(b.id), RelayStatus.switching);
      await waitFor(
        () => a.core.internet.status(b.id) == RelayStatus.online,
        2500,
      );
      expect(bus.dials, 3);
      route('wifi', 5);
      await waitFor(
        () => a.core.internet.status(b.id) == RelayStatus.online,
        2500,
      );
      expect(bus.dials, 4);
      expect(m.waiting, isTrue);
      await a.core.setRetryPaused(m.id, false);
      await waitFor(() => m.status == 'delivered', 2500);
      expect(m['deliveryRoute'], 'wifi');
    },
  );

  test(
    'LoRa only stops sockets across network changes until disabled',
    () async {
      await prepare();
      await pair();
      a.mesh.emit('radioOnly', {'enabled': true});
      await waitFor(() => a.core.internet.radioOnly);
      route('mobile', 1);
      await pause(110);
      expect(bus.clients, hasLength(1));
      expect(a.core.internet.status(b.id), RelayStatus.offline);
      a.mesh.emit('radioOnly', {'enabled': false});
      await waitFor(
        () => a.core.internet.status(b.id) == RelayStatus.online,
        2500,
      );
      expect(bus.dials, 3);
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
    'losing the local first hop immediately tries the authenticated relay',
    () async {
      await prepare();
      route('mobile', 1);
      await pair();
      final node = a.core.nodeOf(b.id)!;
      link(node, 'ble');
      vias().clear();
      a.mesh.sendHook = (p) async => 1;
      final m = await a.core.sendText(b.id, 'pe drum');
      await waitFor(() => vias().contains(node));
      link(node, 'ble', up: false);
      await waitFor(() => m.status == 'delivered', 1200);
      expect(m['deliveryRoute'], 'mobile');
      expect(vias(), [node]);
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
    'an internet relay cannot preempt an in-flight mesh thumbnail',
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
      await pair();
      await pause(40);
      expect(m.status, 'sending');
      expect(vias(), ['radio']);
      await a.mesh.rawSend(held!);
      await waitFor(() => m.status == 'delivered');
      expect(m['deliveryRoute'], 'radio');
      expect(m['viaInternet'], isNull);
    },
  );

  test(
    'an opted-in relay can take over a radio text when the contact returns',
    () async {
      await prepare();
      route('mobile', 1);
      link('station', 'lora');
      vias().clear();
      a.mesh.sendHook = (_) async => 1;
      final m = await a.core.sendText(b.id, 'mesaj scurt');
      await waitFor(() => vias().contains('radio'));
      await pair();
      await waitFor(() => m.status == 'delivered', 1200);
      expect(m['deliveryRoute'], 'mobile');
      expect(vias(), ['radio']);
      expect(b.state.msgs(a.id)!.where((x) => x.text == m.text), hasLength(1));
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

  test('no traffic by default, both parties must agree on a relay', () async {
    await prepare();
    expect(bus.clients, isEmpty);
    await a.core.setInternetRelays(b.id, [server]);
    await b.core.setInternetRelays(a.id, [other]);
    await waitFor(() => a.core.internet.status(b.id) == RelayStatus.waiting);
    final m = await a.core.sendText(b.id, 'Salut');
    await waitFor(() => m.waiting);
    expect(m.delivered, 0);
    expect(b.state.msgs(a.id)!.any((m) => m.text == 'Salut'), false);
    await b.core.setInternetRelays(a.id, [server]);
    await waitFor(() => m.status == 'delivered', 5000);
    expect(m['viaInternet'], true);
    expect(await a.core.db.isQueued(m.id), false);
  });

  test(
    'encrypted bidirectional messages, location, reply and remote deletion',
    () async {
      await prepare();
      await pair();
      bus.duplicate = true;
      final m = await a.core.sendText(b.id, 'text privat România');
      await waitFor(() => m.status == 'delivered', 4000);
      final seen = b.state.msgs(a.id)!.where((x) => x.text == m.text);
      expect(seen, hasLength(1));
      final answer = await b.core.sendText(
        a.id,
        'geo:44.425,26.103',
        seen.single.id,
      );
      await waitFor(() => answer.status == 'delivered', 4000);
      expect(a.state.msgs(b.id)!.last.re?['text'], m.text);
      for (final packet in bus.packets) {
        final wire = packet.topic + latin1.decode(packet.body);
        for (final v in ['text privat', 'geo:', a.id, b.id, m.id]) {
          expect(wire, isNot(contains(v)));
        }
      }
      await a.core.unsendMessage(b.id, m.id);
      await waitFor(() => seen.isEmpty, 4000);
    },
  );

  test(
    'malformed encrypted payload never acknowledges or stores text',
    () async {
      await prepare();
      await pair();
      bus.tamper = true;
      final m = await a.core.sendText(b.id, 'invalid');
      await waitFor(() => m.waiting, 4000);
      expect(await a.core.db.isQueued(m.id), true);
      expect(b.state.msgs(a.id)!.any((x) => x.text == m.text), false);
      bus.tamper = false;
      await a.core.retry(m.id);
      expect(m.status, 'delivered');
    },
  );

  test(
    'Automatic MQTT ranks by RTT, retries the next two, then skips failed relays',
    () async {
      await prepare();
      bus.delay[publicMqttRelays.first] = 60;
      bus.delay[publicMqttRelays[1]] = 30;
      await pair(publicMqttRelays);
      await pause(450);
      final net = a.core.internet;
      expect(net.bestRelay(b.id), publicMqttRelays.last);
      bus.drop.addAll(publicMqttRelays.skip(1));
      bus.packets.clear();
      final m = await a.core.sendText(b.id, 'trei rute');
      await waitFor(() => m.status == 'delivered', 5000);
      expect(
        bus.packets.map((p) => p.address).toSet().toList(),
        publicMqttRelays.reversed.toList(),
      );
      expect(net.bestRelay(b.id), publicMqttRelays.first);
      bus.packets.clear();
      final n = await a.core.sendText(b.id, 'releu disponibil');
      await waitFor(() => n.status == 'delivered', 5000);
      expect(bus.packets.map((p) => p.address).toSet(), {
        publicMqttRelays.first,
      });
      expect(b.state.msgs(a.id)!.where((x) => x.text == m.text), hasLength(1));
    },
  );

  test('secondary relay works when the first one stops delivering', () async {
    await prepare();
    await pair([server, other]);
    await pause(80);
    bus.drop.add(server);
    bus.packets.clear();
    final m = await a.core.sendText(b.id, 'backup');
    await waitFor(() => m.status == 'delivered', 4000);
    expect(bus.packets.map((p) => p.address).toSet(), {server, other});
    expect(b.state.msgs(a.id)!.where((x) => x.text == m.text), hasLength(1));
  });

  test(
    'a direct link has priority even when two relays are available',
    () async {
      await prepare();
      await pair([server, other]);
      a.mesh.offline = b.mesh.offline = false;
      connect(a.mesh, b.mesh);
      await pause(100);
      bus.packets.clear();
      final m = await a.core.sendText(b.id, 'local');
      await waitFor(() => m.status == 'delivered', 4000);
      expect(m['viaInternet'], isNull);
      expect(bus.packets, isEmpty);
    },
  );

  test(
    'internet leaves paused messages and attachments in local storage',
    () async {
      await prepare();
      final doc = await a.core.sendAttachment(
        b.id,
        file(random(24), 'image/jpeg'),
        'image',
      );
      await waitFor(() => doc.waiting);
      final m = await a.core.sendText(b.id, 'paused');
      await waitFor(() => m.waiting);
      await a.core.setRetryPaused(m.id, true);
      await pair();
      await pause(60);
      expect(m.waiting, true);
      await a.core.setRetryPaused(m.id, false);
      await waitFor(() => m.status == 'delivered', 4000);
      expect(doc.waiting, true);
      expect(withAtt(b, a.id), isNull);
    },
  );
  test(
    'disabling and deleting a contact closes routes and clears stored settings',
    () async {
      await prepare();
      await pair();
      expect(await a.core.db.get('relays', b.id), [server]);
      await a.core.setInternetRelays(b.id, []);
      expect(a.core.internet.status(b.id), RelayStatus.off);
      expect(await a.core.db.get('relays', b.id), isNull);
      await b.core.deleteContact(a.id);
      expect(bus.clients, isEmpty);
      expect(await b.core.db.get('relays', a.id), isNull);
    },
  );

  test('lost receipt keeps message queued and retry is idempotent', () async {
    await prepare();
    await pair();
    bus.loseReceipt = true;
    final m = await a.core.sendText(b.id, 'lost receipt');
    await waitFor(() => m.waiting, 4000);
    expect(b.state.msgs(a.id)!.last.text, m.text);
    bus.loseReceipt = false;
    await a.core.retry(m.id);
    expect(m.status, 'delivered');
    expect(b.state.msgs(a.id)!.where((x) => x.text == m.text), hasLength(1));
  });

  test(
    'restart restores encrypted routes and pending message without a local link',
    () async {
      await prepare();
      await pair();
      await b.core.setInternetRelays(a.id, []);
      final m = await a.core.sendText(b.id, 'after restart');
      await waitFor(() => m.waiting, 4000);
      await a.core.close();
      cores.remove(a.core);
      final restarted = Core(
        mesh: a.mesh,
        raw: a.core.raw,
        relayDial: bus.dial,
        notifier: (_) {},
        timing: timing,
      );
      cores.add(restarted);
      await restarted.init();
      expect(restarted.internet.addresses(b.id), [server]);
      expect(restarted.state.outbox.containsKey(m.id), isTrue);
      await b.core.setInternetRelays(a.id, [server]);
      await waitFor(() => !restarted.state.outbox.containsKey(m.id), 4000);
      expect(b.state.msgs(a.id)!.last.text, m.text);
    },
  );

  test(
    'group fanout shares the connection but uses separate encrypted topics',
    () async {
      await prepare();
      a.mesh.offline = b.mesh.offline = false;
      final c = await make('Ina');
      await a.core.addContactFromLink(c.link);
      await unlock(a, c);
      final group = await a.core.createGroup('Weekend', [b.id, c.id]);
      await waitFor(
        () => [
          b,
          c,
        ].every((u) => u.state.chats.any((chat) => chat.id == group.id)),
        4000,
      );
      a.mesh.offline = b.mesh.offline = c.mesh.offline = true;
      await pair();
      await a.core.setInternetRelays(c.id, [server]);
      await c.core.setInternetRelays(a.id, [server]);
      await waitFor(
        () => [
          b,
          c,
        ].every((u) => a.core.internet.status(u.id) == RelayStatus.online),
        4000,
      );
      expect(bus.clients, hasLength(3));
      expect(
        bus.clients.singleWhere((w) => w.topics.length == 2).topics.toSet(),
        hasLength(2),
      );
      final m = await a.core.sendText(group.id, 'weekend');
      await waitFor(() => m.status == 'delivered', 4000);
      expect(m.delivered, 2);
      for (final u in [b, c]) {
        expect(u.state.msgs(group.id)!.last.text, m.text);
      }
    },
  );

  test('development mesh cannot enable the production transport', () async {
    final x = await user('Ion');
    final y = await user('Ana');
    cores.addAll([x.core, y.core]);
    await x.core.addContactFromLink(y.link);
    await expectLater(
      x.core.setInternetRelays(y.id, [server]),
      throwsStateError,
    );
    expect(x.core.internet.status(y.id), RelayStatus.off);
  });
  final ca = Platform.environment['MESSENGER_TEST_CA'];
  if (ca != null) {
    const local = '127.0.0.1:18660';
    test(
      'real TLS broker rejects a certificate outside the trust store',
      () async {
        await expectLater(
          MqttRelay.connect(
            RelayAddress.parse(local),
            ['test'],
            (_, _) {},
            () {},
          ),
          throwsA(isA<HandshakeException>()),
        );
      },
    );
    test(
      'local Mosquitto TLS handshake and delivered message between two cores',
      () async {
        final context = SecurityContext(withTrustedRoots: false)
          ..setTrustedCertificates(ca);
        await prepare(
          (addr, topics, input, down) =>
              MqttRelay.connect(addr, topics, input, down, context: context),
        );
        await pair([local]);
        a.mesh.emit('relayVisibility', {'background': true});
        a.mesh.emit('relayVisibility', {'background': false, 'awayMs': 60000});
        // Let the urgent PINGRESP deadline pass on the real TLS socket.
        await pause(4300);
        expect(a.core.internet.status(b.id), RelayStatus.online);
        final m = await a.core.sendText(b.id, 'Salut prin TLS');
        await waitFor(() => m.status == 'delivered', 5000);
        expect(b.state.msgs(a.id)!.last.text, m.text);
        expect(m['viaInternet'], isTrue);
        route('mobile', 1);
        await waitFor(
          () => a.core.internet.status(b.id) == RelayStatus.online,
          5000,
        );
        final second = await a.core.sendText(b.id, 'După reconectare');
        await waitFor(() => second.status == 'delivered', 5000);
        expect(second['deliveryRoute'], 'mobile');
        expect(b.state.msgs(a.id)!.last.text, second.text);
      },
    );
  }
}
